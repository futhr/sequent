defmodule Sequent.Induction do
  @moduledoc """
  Proves claims about loops.

  A claim about `f(x)` cannot be found by looking at one step of `f`. But if the claim holds for all smaller values, one
  step is often enough. That is what is asked here: the claim for its variables, given the same claim for the values with
  which the functions in it call themselves.

  ## Why this is right

  Each smaller instance is given only under three conditions: the values have the types of the variables, they pass
  `requires`, and a measure of them is smaller than the measure of the variables but not below zero. All instances in one
  question use the same measure. There is no endless way down from any number, so the claim holds for all values. Nothing
  depends on whether a function in the claim ends: "returns" is a part of what the claim says.
  """

  alias Sequent.Claim
  alias Sequent.Goal
  alias Sequent.Program
  alias Sequent.State
  alias Sequent.Term
  alias Sequent.Termination.Measure

  @fuel 12_000
  # So many smaller instances are given at once.
  @most_instances 8

  @typedoc "How a claim was proved."
  @type way :: :direct | {:induction, tuple()}

  @doc """
  Looks for a proof. Gives the way that worked, and the state that was read for it. When no values pass `requires`, there is
  nothing to prove, and that is said instead.
  """
  @spec prove(Program.t(), Goal.t(), Claim.session(), keyword()) ::
          {{:proved, way(), State.t()} | {:open, State.t() | nil} | :empty, Claim.session()}
  def prove(program, goal, session, opts \\ []) do
    strict = Goal.strict(goal)
    stronger = strict || goal

    steps =
      [
        fn session -> direct(program, stronger, session, opts) end,
        fn session -> by_induction(program, stronger, session, 1, opts) end,
        fn session -> by_induction(program, stronger, session, 2, opts) end
      ] ++ if(strict, do: [fn session -> direct(program, goal, session, opts) end], else: [])

    Enum.reduce_while(steps, {{:open, nil}, session}, fn step, {_, session} ->
      case step.(session) do
        {{:proved, _, _}, _} = done -> {:halt, done}
        {:empty, _} = done -> {:halt, done}
        other -> {:cont, other}
      end
    end)
  catch
    {:sequent, :out_of_fuel} -> {{:open, nil}, session}
  end

  defp start(program, goal, opts) do
    # A function never helps with what it ensures itself.
    distrusted = List.wrap(goal.function) ++ Keyword.get(opts, :distrusted_ensures, [])

    settings = [
      trust_specs: true,
      trust_ends: true,
      trust_ensures: true,
      equations: true,
      fuel: @fuel
    ]

    program
    |> State.new(settings |> Keyword.merge(opts) |> Keyword.put(:distrusted_ensures, distrusted))
    |> Goal.variables(goal)
  end

  defp direct(program, goal, session, opts) do
    {variables, state} = start(program, goal, opts)
    {reading, state} = Goal.read(state, goal, variables)
    {empty?, session} = Claim.empty?(session, state, reading.given)
    if empty?, do: {:empty, session}, else: ask(session, state, reading, :direct)
  end

  # `depth` says how often a loop is followed from a variable: into its parts, and into the parts of those.
  defp by_induction(program, goal, session, depth, opts) do
    {variables, state} = start(program, goal, opts)
    state = split(state, variables)
    {reading, state} = Goal.read(state, goal, variables)
    instances = instances(state.equations.unfolded, variables)

    {reading, state} =
      if depth == 1 do
        {reading, state}
      else
        parts = instances |> Enum.concat() |> Enum.uniq()
        {variables, state} = start(program, goal, opts)
        state |> split(variables ++ parts) |> Goal.read(goal, variables)
      end

    {smaller, state} =
      Enum.map_reduce(instances, state, fn values, state ->
        {fits, state} = Goal.fits(state, goal, values)
        {reading, state} = Goal.read(state, goal, values)
        {{values, fits, reading}, state}
      end)

    changing =
      for {variable, at} <- Enum.with_index(variables),
          Enum.any?(instances, &(Enum.at(&1, at).term != variable.term)),
          do: at

    program
    |> Measure.candidates(goal.types, changing)
    |> Enum.reduce_while({{:open, state}, session}, fn measure, {_, session} ->
      with_instances = given(state, smaller, variables, measure)

      case ask(session, with_instances, reading, {:induction, measure}) do
        {{:proved, _, _}, _} = done -> {:halt, done}
        other -> {:cont, other}
      end
    end)
  end

  defp ask(session, state, reading, way) do
    claim =
      Term.any([Term.negate(reading.given), Term.all([reading.returns, reading.holds])])

    case Claim.holds(session, state, claim) do
      {:proved, session} -> {{:proved, way, state}, session}
      {_, session} -> {{:open, state}, session}
    end
  end

  defp split(state, values) do
    split = MapSet.new(values, & &1.term)
    %{state | equations: %{state.equations | split: split}}
  end

  # The values with which the functions call themselves, where they stand for variables of the claim. When two functions
  # change different variables, both changes are made together too.
  defp instances(unfolded, variables) do
    changes =
      for %{arguments: arguments, calls: calls} <- Enum.reverse(unfolded),
          call <- Enum.reverse(calls),
          change = change(variables, Enum.zip(arguments, call)),
          change != %{},
          uniq: true,
          do: change

    together =
      for {a, at} <- Enum.with_index(changes),
          b <- Enum.drop(changes, at + 1),
          both = Map.merge(a, b),
          both == Map.merge(b, a),
          do: both

    for change <- (changes ++ together) |> Enum.uniq() |> Enum.take(@most_instances) do
      for variable <- variables, do: Map.get(change, variable.term, variable)
    end
  end

  defp change(variables, pairs) do
    for variable <- variables,
        {argument, value} <- pairs,
        argument.term == variable.term and value.term != variable.term,
        into: %{},
        do: {variable.term, value}
  end

  defp given(state, smaller, variables, measure) do
    {whole, state} = Measure.of(state, measure, variables)

    Enum.reduce(smaller, state, fn {values, fits, reading}, state ->
      {part, state} = Measure.of(state, measure, values)
      smaller? = Term.all([fits, reading.given, {:>=, [part, 0]}, {:<, [part, whole]}])
      claim = Term.all([reading.returns, reading.holds])
      State.fact(state, Term.any([Term.negate(smaller?), claim]))
    end)
  end
end
