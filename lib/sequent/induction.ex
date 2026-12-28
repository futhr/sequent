defmodule Sequent.Induction do
  @moduledoc """
  Proves recursive claims using smaller instances of the same claim.

  A claim about `f(x)` cannot be found by looking at one step of `f`. But if the claim holds for all smaller values, one
  step is often enough. That is what is asked here: the claim for its variables, given the same claim for the values with
  which the functions in it call themselves.

  ## Why this is right

  Each smaller instance is given only under three conditions: the values have the types of the variables, they pass
  `requires`, and a measure of them is smaller than the measure of the variables but not below zero. All instances in one
  question use the same measure. There is no endless way down from any number, so the claim holds for all values. Nothing
  depends on whether a function in the claim ends: "returns" is a part of what the claim says.
  """

  alias Sequent.Candidate
  alias Sequent.Claim
  alias Sequent.Engine.Session
  alias Sequent.Facts
  alias Sequent.Goal
  alias Sequent.Induction.Prefix
  alias Sequent.Program
  alias Sequent.State
  alias Sequent.Term
  alias Sequent.Termination.Measure
  alias Sequent.Value

  @fuel 12_000
  # So many smaller instances are given at once.
  @most_instances 8

  @typedoc """
  How a claim was proved: from the code as it stands, by looking at each shape of its variables, or by induction with a
  measure.
  """
  @type way :: :direct | :cases | :prefix | {:tactic, module()} | {:induction, tuple()}

  @doc """
  Looks for a proof. Gives the way that worked, and the state that was read for it. When no values pass `requires`, there is
  nothing to prove, and that is said instead.

  Options: `:facts`, proved facts that may be used; `:steps`, a counted limit for each question; `:depths`, how
  often variables are taken apart, `[1, 2]` unless told otherwise; `:certificate`, see
  `Sequent.Engine.prove/3`; and those of `Sequent.State.new/2`.
  """
  @spec prove(Program.t(), Goal.t(), Claim.session(), keyword()) ::
          {{:proved, way(), State.t()} | {:open, State.t() | nil} | :empty, Claim.session()}
  def prove(program, goal, session, opts \\ []) do
    strict = Goal.strict(goal)
    stronger = strict || goal
    ways = ways(program, stronger, opts)

    steps =
      [fn session -> direct(program, stronger, session, opts) end] ++
        for(
          depth <- Keyword.get(opts, :depths, [1, 2]),
          way <- ways,
          do: fn session -> by_induction(program, stronger, session, {way, depth}, opts) end
        ) ++
        if(strict, do: [fn session -> direct(program, goal, session, opts) end], else: [])

    case first_proof(steps, session) do
      {{:open, _} = open, session} ->
        case Prefix.prove(program, goal, session, opts) do
          {:open, session} -> custom(program, goal, open, session, opts)
          done -> done
        end

      done ->
        done
    end
  catch
    {:sequent, :out_of_fuel} -> {{:open, nil}, short(session, opts)}
  end

  # A proposal only chooses the next obligation. It supplies no terms or evidence.
  defp custom(program, goal, open, session, opts) do
    Enum.reduce_while(goal.tactics, {open, session}, fn {mod, step}, {_, session} ->
      case attempt(step, program, goal, session, opts) do
        {{:proved, _, state}, session} -> {:halt, {{:proved, {:tactic, mod}, state}, session}}
        {_, session} -> {:cont, {open, session}}
      end
    end)
  end

  defp attempt({:prefixes, words}, program, goal, session, opts),
    do: Prefix.propose(program, goal, words, session, opts)

  defp attempt({:induct, {slots, depth}}, program, goal, session, opts) do
    by_induction(program, goal, session, {Enum.map(slots, &(&1 - 1)), depth}, opts)
  catch
    {:sequent, :out_of_fuel} -> {:open, session}
  end

  defp first_proof(steps, session) do
    Enum.reduce_while(steps, {{:open, nil}, session}, fn step, {_, session} ->
      case step.(session) do
        {{:proved, _, _}, _} = done -> {:halt, done}
        {:empty, _} = done -> {:halt, done}
        other -> {:cont, other}
      end
    end)
  end

  # A limit that somebody set for this very question is there to be used up. It says nothing about the claim.
  defp short(session, opts),
    do: if(opts[:steps], do: session, else: Session.note(session, :budget))

  @doc "Can it be shown that no allowed value gives a result?"
  @spec never_returns?(Program.t(), Goal.t(), Claim.session()) :: {boolean(), Claim.session()}
  def never_returns?(program, goal, session) do
    {variables, state} = start(program, goal, [])
    {reading, state} = Goal.question(state, goal, variables)
    never = Term.any([Term.negate(reading.given), Term.negate(reading.returns)])
    {outcome, session} = Claim.holds(session, state, never)
    {outcome == :proved, session}
  catch
    {:sequent, :out_of_fuel} -> {false, session}
  end

  @doc """
  Lists of values with which the claim could fail, or with `:allowed`, that pass its conditions. They come from
  the engine, so they are a hint and no evidence, see `Sequent.Candidate`.
  """
  @spec candidates(Program.t(), Goal.t(), Claim.session(), :failing | :allowed, pos_integer()) ::
          {[[term()]], Claim.session()}
  def candidates(program, goal, session, which, count) do
    {variables, state} = start(program, goal, [])
    {reading, state} = Goal.question(state, goal, variables)

    condition =
      if which == :allowed,
        do: reading.given,
        else: Term.all([reading.given, Term.negate(Term.all([reading.returns, reading.holds]))])

    Candidate.find(session, state, Enum.zip(variables, goal.types), condition, count)
  catch
    {:sequent, :out_of_fuel} -> {[], session}
  end

  @doc "The positions of the variables that a loop in the claim goes through as a list."
  @spec lists(Program.t(), Goal.t(), keyword()) :: [non_neg_integer()]
  def lists(program, goal, opts \\ []) do
    {variables, state} = start(program, goal, opts)
    {_, state} = Goal.question(state, goal, variables)
    gone_through = for {_, call} <- state.equations.read, value <- call.lists, do: value.term
    for {variable, at} <- Enum.with_index(variables), variable.term in gone_through, do: at
  catch
    {:sequent, :out_of_fuel} -> []
  end

  # So many functions are followed one by one.
  @most_ways 4

  # Which variables to take apart. Mostly it is enough to follow one function of the claim, by those of its arguments on which
  # it decides what to do. That gives small questions. In the end all variables are taken apart together.
  defp ways(program, goal, opts) do
    {variables, state} = start(program, goal, opts)
    {_, state} = Goal.question(state, goal, variables)
    terms = Enum.map(variables, & &1.term)

    single =
      state.equations.read
      |> Map.values()
      |> Enum.map(fn call ->
        for %{term: term} <- call.decisive,
            term in terms,
            do: Enum.find_index(terms, &(&1 == term))
      end)
      |> Enum.reject(&(&1 == []))
      |> Enum.map(&(&1 |> Enum.uniq() |> Enum.sort()))
      |> Enum.frequencies()
      |> Enum.sort_by(fn {way, count} -> {-count, way} end)
      |> Enum.map(&elem(&1, 0))
      |> Enum.take(@most_ways)

    all = Enum.to_list(0..(length(terms) - 1)//1)
    [all | Enum.reverse(single)] |> Enum.reverse() |> Enum.uniq()
  end

  defp start(program, goal, opts) do
    opts = Keyword.drop(opts, [:facts, :steps, :certificate, :depths])
    # A function never helps with what it ensures itself.
    distrusted = List.wrap(goal.function) ++ Keyword.get(opts, :distrusted_ensures, [])

    settings = [
      trust_specs: true,
      generic_specs: true,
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
    {reading, state} = Goal.question(state, goal, variables)
    {empty?, session} = Claim.empty?(session, state, reading.given)

    if empty?,
      do: {:empty, session},
      else: ask(session, Facts.say(state, Keyword.get(opts, :facts, [])), reading, :direct, opts)
  end

  # `way` has the positions of the variables that are taken apart. `depth` says how often: into their parts, and into the
  # parts of those.
  defp by_induction(program, goal, session, {way, depth}, opts) do
    {variables, state} = start(program, goal, opts)
    apart = Enum.map(way, &Enum.at(variables, &1))
    state = split(state, apart)
    {reading, state} = Goal.question(state, goal, variables)
    instances = instances(state.equations.unfolded, variables, apart)

    {reading, state} =
      if depth == 1 do
        {reading, state}
      else
        parts = for instance <- instances, at <- way, do: Enum.at(instance, at)
        state |> again() |> split(apart ++ parts) |> Goal.question(goal, variables)
      end

    {smaller, state} =
      Enum.map_reduce(instances, state, fn values, state ->
        {fits, state} = Goal.fits(state, goal, values)
        {reading, state} = Goal.read(state, goal, values, fits)
        {{values, fits, reading}, state}
      end)

    state = Facts.say(state, Keyword.get(opts, :facts, []))

    changing =
      for {variable, at} <- Enum.with_index(variables),
          Enum.any?(instances, &(Enum.at(&1, at).term != variable.term)),
          do: at

    # Without smaller instances it is only a question about the shapes of the variables.
    measures =
      if instances == [],
        do: [nil],
        else:
          program
          |> Measure.candidates(goal.types, changing)
          |> Measure.likely(variables, instances)

    Enum.reduce_while(measures, {{:open, state}, session}, fn measure, {_, session} ->
      with_instances = if measure, do: given(state, smaller, variables, measure), else: state
      way = if measure, do: {:induction, measure}, else: :cases

      case ask(session, with_instances, reading, way, opts) do
        {{:proved, _, _}, _} = done -> {:halt, done}
        other -> {:cont, other}
      end
    end)
  end

  defp ask(session, state, reading, way, opts) do
    claim =
      Term.any([Term.negate(reading.given), Term.all([reading.returns, reading.holds])])

    case Claim.holds(session, state, claim, Keyword.take(opts, [:steps, :certificate])) do
      {:proved, session} ->
        {{:proved, way, put_in(state.equations.asked, claim)}, session}

      {outcome, session} when outcome == :budget or state.equations.limited ->
        {{:open, state}, short(session, opts)}

      {_, session} ->
        {{:open, state}, session}
    end
  end

  # The claim is read once more, from the same state. The smaller instances have names in their terms, and in a new state these names
  # would stand for something else.
  defp again(state),
    do: %{state | fuel: @fuel, equations: %{state.equations | read: %{}, unfolded: []}}

  defp split(state, values) do
    split = MapSet.new(values, & &1.term)
    %{state | equations: %{state.equations | split: split}}
  end

  # The values with which the functions call themselves, where they stand for variables of the claim. When two functions
  # change different variables, both changes are made together too. A measure falls most often because a variable was taken
  # apart, so the instances that change such a variable come first.
  defp instances(unfolded, variables, apart) do
    changes =
      for %{arguments: arguments, calls: calls} <- Enum.reverse(unfolded),
          call <- Enum.reverse(calls),
          change = change(variables, Enum.zip(arguments, call)),
          change != %{},
          do: change

    changes = Enum.uniq_by(changes, &Value.only_terms/1)

    together =
      for {a, at} <- Enum.with_index(changes),
          b <- Enum.drop(changes, at + 1),
          both = Map.merge(a, b),
          Value.only_terms(both) == Value.only_terms(Map.merge(b, a)),
          do: both

    (changes ++ together)
    |> Enum.uniq_by(&Value.only_terms/1)
    |> Enum.sort_by(fn change -> not Enum.any?(apart, &is_map_key(change, &1.term)) end)
    |> Enum.take(@most_instances)
    |> Enum.map(fn change -> Enum.map(variables, &Map.get(change, &1.term, &1)) end)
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
