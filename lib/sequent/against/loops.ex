defmodule Sequent.Against.Loops do
  @moduledoc """
  Compares two versions of a loop that was written in another way.

  Reading both versions once is not enough when one of them calls itself and the other calls `Enum.map/2`. But "both do the same for
  this list" follows from "both do the same for its tail", so it can be proved by induction, as a law would be. See
  `Sequent.Induction`.

  The claim is that both versions return the same value, or that neither of them returns. A loop without an end is one that does not
  return. Only functions without effects are compared in this way.
  """

  alias Sequent.Against.Comparison
  alias Sequent.Against.Edits
  alias Sequent.Answer
  alias Sequent.Calls
  alias Sequent.Claim
  alias Sequent.Engine.Session
  alias Sequent.Eval.Call
  alias Sequent.Goal
  alias Sequent.Identity
  alias Sequent.Induction
  alias Sequent.Models
  alias Sequent.Program
  alias Sequent.Purity
  alias Sequent.Short
  alias Sequent.Specs
  alias Sequent.State
  alias Sequent.Term
  alias Sequent.Types
  alias Sequent.Types.Form

  # A short form is read as the long one, as in every comparison.
  @options [longhand: true]
  # Whoever compares versions waits for the answer, and most open functions stay open. More steps proved nothing more on the
  # history set.
  @limits [steps: 20_000, depths: [1]]
  # Nothing that the project says about itself is believed.
  @strict [trust_specs: false, generic_specs: false, trust_ends: false, trust_ensures: false] ++
            @options

  @any {:form, :any}
  @list {:form, {:list, @any, false}}

  @doc """
  Could an induction help here?

  Both versions have to be without effects, and one of them goes through something with a function of the library or with a loop that
  the other version does not have. A loop that is the same in both is the same unknown for the engine, and needs no induction.
  """
  @spec rewritten?(Program.t(), mfa()) :: boolean()
  def rewritten?(program, {module, name, arity}) do
    both = for side <- [:new, :old], do: {side, module, name, arity}

    Enum.all?(both, &(Calls.of(program, &1) != nil and Purity.pure?(program, &1))) and
      differ?(Enum.map(both, &loops(program, &1)))
  end

  defp differ?([new, old]), do: new != old or Enum.any?(new, &(&1 == :library))

  # Where the same functions of the library are called, they can be called in another order.
  defp loops(program, function) do
    for {_, module, name, arity} = called <- Calls.reachable(program, function),
        loop = loop(program, called, Models.for({module, name, arity})),
        into: MapSet.new(),
        do: loop
  end

  defp loop(program, {_, module, _, _} = function, nil) do
    if Program.own?(program, module) and Calls.recursive?(program, function),
      do: Identity.of(program, function)
  end

  defp loop(_, _, _), do: :library

  @doc "Looks for a proof that both versions do the same. `nil` means that none was found."
  @spec compare(Program.t(), mfa(), Session.t()) :: {Answer.t() | nil, Session.t()}
  def compare(program, function, session) do
    inputs = inputs(program, function)

    options = @limits ++ Keyword.put(@strict, :trust_specs, true)

    case Induction.prove(program, goal(program, function, inputs), session, options) do
      {{:proved, _, state}, session} ->
        {Comparison.proved(program, function, inputs, state), session}

      {_, session} ->
        {nil, session}
    end
  end

  @doc """
  The same, one edited place at a time. See `Sequent.Against.Edits`.

  This works for functions with effects too, as long as the edited places have none.
  """
  @spec by_pieces(Program.t(), mfa(), Session.t()) :: {Answer.t() | nil, Session.t()}
  def by_pieces(program, {module, name, arity} = function, session) do
    types =
      if inputs(program, function) == :spec,
        do: Specs.arguments(program, {:new, module, name, arity}),
        else: []

    context = %{program: program, function: function, types: types}

    case Edits.same(program, function, session, &same_piece(context, &1, &2)) do
      {nil, session} ->
        {nil, session}

      {%{proofs: proofs, assumed: assumed}, session} ->
        {Comparison.proved(
           program,
           function,
           inputs_of(proofs),
           leans_on(program, proofs, assumed)
         ), session}
    end
  end

  # What was believed for one of the pieces was believed for the function.
  defp leans_on(program, proofs, assumed) do
    start = %{State.new(program) | assumed: MapSet.new(assumed)}

    Enum.reduce(proofs, start, fn %{state: state}, all ->
      %{
        all
        | assumed: MapSet.union(all.assumed, state.assumed),
          trusted: MapSet.union(all.trusted, state.trusted)
      }
    end)
  end

  defp inputs_of(proofs), do: if(Enum.any?(proofs, & &1.declared?), do: :spec, else: :any)

  defp same_piece(context, piece, session) do
    {types, session} = types(context, piece, session)
    goal = piece_goal(context, piece, types)
    # Without a loop there is only one question.
    limits = if loops?(context, piece), do: @limits, else: Keyword.put(@limits, :depths, [])

    case Induction.prove(context.program, goal, session, limits ++ @strict) do
      {{:proved, _, state}, session} ->
        {%{state: state, declared?: declared?(context, piece)}, session}

      {_, session} ->
        {nil, session}
    end
  end

  # Did a `@spec` say something about the variables of a piece?
  defp declared?(context, piece) do
    positions = piece.arguments ++ Enum.flat_map(piece.shared, & &1.arguments)
    Enum.any?(positions, &(is_integer(&1) and declared(context, &1) != @any))
  end

  defp loops?(%{program: program, function: {module, _, _}}, piece) do
    loop? = fn {_, module, name, arity} = function ->
      loop(program, function, Models.for({module, name, arity})) != nil
    end

    Enum.any?([:new, :old], &Edits.leads_to?(program, &1, module, piece[&1], loop?))
  end

  defp piece_goal(%{function: {module, name, _} = function}, piece, types) do
    [new, old] =
      for side <- [:new, :old] do
        variables = piece.variables[side]
        {{side, module, name, length(variables)}, [{[], variables, [], piece[side]}]}
      end

    %Goal{
      claim: {:same, function},
      module: module,
      types: types,
      requires: [],
      body: elem(new, 0),
      clauses: [],
      versions: {new, old}
    }
  end

  # An argument has the type that its `@spec` says. A shared expression can be a list whatever it is made from, as `Enum.sort(list)`
  # is, and most loops need to know that.
  defp types(context, piece, session) do
    Enum.map_reduce(piece.arguments, session, fn
      {:shared, number}, session ->
        shared = Enum.at(piece.shared, number)
        known = Enum.map(shared.arguments, &declared(context, &1))
        list? = &match?({:list, _, _}, Form.of(context.program, &1))
        types = Enum.concat(known |> Enum.uniq() |> Enum.filter(list?), [@list])
        code = {[], shared.variables, [], shared.code}
        list_type(context, {code, known}, types, session)

      at, session ->
        {declared(context, at), session}
    end)
  end

  defp declared(_, nil), do: @any
  defp declared(context, at), do: Enum.at(context.types, at, @any)

  # The first of some types that the value of an expression has whenever there is one.
  defp list_type(_, _, [], session), do: {@any, session}

  defp list_type(context, {code, known} = asked, [type | rest], session) do
    {module, name, _} = context.function
    function = {:new, module, name, length(known)}
    state = State.new(context.program, @strict)
    {values, state} = Enum.map_reduce(known, %{state | module: module}, &Types.input(&2, &1))
    {value, state} = Call.read(state, function, values, [code])
    {fits, _, state} = Types.goal(state, type, value)
    claim = Term.any([state.raised, fits])
    {outcome, session} = Claim.holds(session, state, claim, steps: @limits[:steps])

    if outcome == :proved,
      do: {type, session},
      else: list_type(context, asked, rest, session)
  end

  @doc "Compares both versions for short lists, see `Sequent.Short`."
  @spec short(Program.t(), mfa(), Session.t()) :: {Short.found(), Session.t()}
  def short(program, function, session),
    do: Short.look(program, goal(program, function, inputs(program, function)), session, @options)

  defp inputs(program, function),
    do: if(Specs.in_both?(program, function), do: :spec, else: :any)

  defp goal(program, {module, name, arity} = function, inputs) do
    [new, old] = for side <- [:new, :old], do: {side, module, name, arity}

    types =
      if inputs == :spec,
        do: Specs.arguments(program, new),
        else: List.duplicate({:form, :any}, arity)

    %Goal{
      claim: {:same, function},
      module: module,
      types: types,
      requires: [],
      body: new,
      clauses: [],
      versions: {new, old}
    }
  end
end
