defmodule Sequent.Against.Comparison do
  @moduledoc """
  Compares one function of the new version with one of the old version.

  Both are read for the same unknown arguments. The question is then whether they return the same value, or both do not
  return, and whether they ask the outside world for the same things in the same order.
  """

  alias Sequent.Against.Late
  alias Sequent.Answer
  alias Sequent.Candidate
  alias Sequent.Engine
  alias Sequent.Engine.Session
  alias Sequent.Eval.Call
  alias Sequent.Identity
  alias Sequent.Problem
  alias Sequent.Program
  alias Sequent.Specs
  alias Sequent.State
  alias Sequent.Term
  alias Sequent.Types
  alias Sequent.Types.Form
  alias Sequent.Value

  @typedoc """
  What is assumed while two functions are compared:

    * `inputs` - `:any`, or only those that both `@spec`s allow;
    * `assume` - which edited functions behave the same: all of them, all but some, only the function itself, or none;
    * `trust_specs` - are `@spec`s of the project believed?
    * `read_packages` - is the code of functions outside of the project read? When both versions make the same calls, their
      names are enough, and not reading them is much faster;
    * `look_below` - with `false`, an answer leans on every function that was taken to behave the same. Otherwise it leans on
      the changed functions below those.
  """
  @type way :: %{
          required(:inputs) => :any | :spec,
          required(:assume) => :edited | {:except, MapSet.t(mfa())} | :itself | :nothing,
          required(:trust_specs) => boolean(),
          required(:read_packages) => boolean(),
          optional(:look_below) => boolean()
        }

  # Two anonymous functions are compared when they are made at about the same step.
  @near 3
  # Functions inside functions are compared down to this level.
  @deepest_function 2
  # After this many questions that ran out of steps, a function is left open. On the history set no proof was ever found
  # after the first one, and each of them takes about half a second.
  @exhausted 2

  @doc "Were so many questions about this function given up that no more are asked?"
  @spec given_up?(Session.t()) :: boolean()
  def given_up?(session), do: session.exhausted >= @exhausted

  @doc "Compares one function in one way."
  @spec compare(Program.t(), mfa(), way(), Session.t()) :: {Answer.t(), Session.t()}
  def compare(program, {module, name, arity} = function, way, session) do
    {outcome, state, session} =
      equal(program, {:new, module, name, arity}, {:old, module, name, arity}, way, session)

    {answer(program, function, way, outcome, state), session}
  end

  @doc "The answer for a function that was proved to do the same for these inputs, given what was read for the proof."
  @spec proved(Program.t(), mfa(), :any | :spec, State.t()) :: Answer.t()
  def proved(program, function, inputs, state),
    do: answer(program, function, %{inputs: inputs}, :proved, state)

  @doc "An answer about a function, before anything is known."
  @spec base(Program.t(), mfa()) :: Answer.t()
  def base(program, {module, name, arity} = function) do
    [{meta, _, _, _} | _] = Program.clauses(program, {:new, module, name, arity})

    %Answer{
      claim: {:same, function},
      verdict: :unknown,
      file: Program.file(program, :new, module),
      line: meta[:line]
    }
  end

  defp answer(program, function, way, outcome, state) do
    answer = %{base(program, function) | detail: %{inputs: way.inputs}}

    case outcome do
      :proved ->
        assumptions = assumptions(state, function, Map.get(way, :look_below, true))

        %{
          answer
          | verdict: if(assumptions == [], do: :proved, else: :proved_if),
            assumptions: assumptions
        }

      kind when kind in [:open, :budget] ->
        %{answer | kind: kind, unknowns: unknowns(state)}

      {:failed, :timeout} ->
        %{answer | verdict: :aborted, kind: :guard}

      other ->
        %{answer | verdict: :aborted, kind: :engine, detail: other}
    end
  end

  defp assumptions(state, function, look_below?) do
    below = fn assumed ->
      assumed |> Enum.flat_map(&changed_below(state.program, &1)) |> Enum.uniq()
    end

    leads_to = if look_below?, do: below.(state.assumed), else: state.assumed
    late = Late.changed(state.program, function)

    same =
      for other <- Enum.uniq(Enum.concat(leads_to, late)), other != function, do: {:same, other}

    specs = state.trusted |> Enum.map(&Specs.assumption/1) |> Enum.uniq()
    Enum.sort(same) ++ Enum.sort(specs)
  end

  defp unknowns(nil), do: []

  defp unknowns(state),
    do: state.unknowns |> Enum.uniq() |> Enum.sort_by(&{&1.at.module, &1.at.line})

  @doc "Asks whether a function of the new version behaves like one of the old version."
  @spec equal(Program.t(), Program.function_id(), Program.function_id(), way(), Session.t()) ::
          {Engine.outcome(), State.t() | nil, Session.t()}
  def equal(program, new, old, way, session) do
    {_, same, state, session} = both(program, new, old, way, session)
    {outcome, session} = ask(session, state, same)
    {outcome, state, session}
  catch
    {:sequent, :out_of_fuel} -> {:budget, nil, session}
  end

  # The arguments, and the condition that both versions do the same for them.
  defp both(program, new, old, way, session) do
    {_, module, name, arity} = new
    assume = if way.assume == :itself, do: {:only, {module, name, arity}}, else: way.assume
    options = [repeatable: true, longhand: true, assume: assume, trust_specs: way.trust_specs]
    state = State.new(program, [read_packages: way.read_packages] ++ options)
    {arguments, state} = inputs(state, new, old, way)
    {one, state} = read(state, new, arguments)
    {two, state} = read(state, old, arguments)
    {state, session} = pair_functions(state, session)
    {arguments, same_outcome(one, two), state, session}
  end

  @doc """
  Lists of arguments of these types for which the two versions could differ. They come from the engine, so they are a
  hint and no evidence, see `Sequent.Candidate`.
  """
  @spec candidates(Program.t(), mfa(), [Form.typed()], Session.t(), pos_integer()) ::
          {[[term()]], Session.t()}
  def candidates(program, {module, name, arity} = function, types, session, count) do
    inputs = if Specs.in_both?(program, function), do: :spec, else: :any
    way = %{inputs: inputs, assume: :edited, trust_specs: true, read_packages: true}
    [new, old] = for side <- [:new, :old], do: {side, module, name, arity}
    {arguments, same, state, session} = both(program, new, old, way, session)
    Candidate.find(session, state, Enum.zip(arguments, types), Term.negate(same), count)
  catch
    {:sequent, :out_of_fuel} -> {[], session}
  end

  defp ask(session, _, true), do: {:proved, session}

  # No proof is looked for once too many questions about a function ran out of steps.
  defp ask(%{exhausted: @exhausted} = session, _, _), do: {:budget, session}

  # Two ways often lead to the same question, for example when no function has a `@spec` that could be trusted.
  defp ask(session, state, claim) do
    problem = Problem.holds(state, claim)
    key = {:asked, :crypto.hash(:sha256, problem.text)}

    case Program.recall(state.program, key) do
      {:ok, outcome} ->
        {outcome, session}

      :error ->
        {outcome, session} =
          Engine.prove(session, problem.text, reference: problem.reference, retry: false)

        if outcome in [:proved, :open, :budget], do: Program.put(state.program, key, outcome)
        {outcome, session}
    end
  end

  defp inputs(state, {_, _, _, arity}, _, %{inputs: :any}) do
    Enum.map_reduce(1..arity//1, state, fn _, state ->
      {symbol, state} = State.fresh(state, :V)
      {Value.new(symbol), state}
    end)
  end

  defp inputs(state, new, old, %{inputs: :spec}) do
    types = Specs.arguments(state.program, new)
    old_types = Specs.arguments(state.program, old)

    types
    |> Enum.zip(old_types)
    |> Enum.map_reduce(state, fn {type, old_type}, state ->
      {value, state} = Types.input(state, type)
      {fits, state} = Types.assume(state, old_type, value)
      {value, State.fact(state, fits)}
    end)
  end

  # Each version starts afresh: nothing has happened yet, and the outside world was not asked anything.
  defp read(state, {side, module, _, _} = function, arguments) do
    run(state, side, module, &Call.read(&1, function, arguments))
  end

  defp run(state, side, module, fun) do
    start = %{
      state
      | side: side,
        module: module,
        raised: false,
        before: false,
        path: [],
        history: :N,
        env: %{},
        stack: []
    }

    {value, after_it} = fun.(start)

    {%{value: value, raised: after_it.raised, history: after_it.history},
     booked(after_it, state, side)}
  end

  # A function that was made in code of a library, on the way through one version, belongs to that version.
  defp booked(state, before, side) do
    {here, earlier} = Enum.split(state.made, length(state.made) - length(before.made))
    %{state | made: Enum.map(here, &put_elem(&1, 0, side)) ++ earlier}
  end

  defp same_outcome(one, two) do
    Term.all([
      Term.equal(one.raised, two.raised),
      Term.equal(one.history, two.history),
      Term.any([one.raised, Value.same(one.value, two.value)])
    ])
  end

  # -- Anonymous functions -----------------------------------------------------------------------

  # Two anonymous functions with different text are one value when they do the same for every argument. Each is
  # paired with at most one other, so that two functions of one version never become equal this way.
  defp pair_functions(state, session, depth \\ 0)

  defp pair_functions(state, session, depth) when depth > @deepest_function, do: {state, session}

  defp pair_functions(state, session, depth) do
    {new, old} = {made(state, :new), made(state, :old)}
    terms = fn functions -> Enum.map(functions, fn {{value, _}, _} -> value.term end) end
    {in_new, in_old} = {terms.(new), terms.(old)}

    pairs =
      for {{p, arity}, i} <- new,
          p.term not in in_old,
          {{q, ^arity}, j} <- old,
          q.term not in in_new,
          abs(i - j) < @near do
        {abs(i - j), p, q, arity}
      end

    {_, state, session} =
      pairs
      |> Enum.sort_by(&elem(&1, 0))
      |> Enum.reduce({MapSet.new(), state, session}, fn {_, p, q, arity},
                                                        {used, state, session} ->
        if p.term in used or q.term in used do
          {used, state, session}
        else
          {same?, session} = same_function?(state, {p, q, arity}, session, depth)

          if same?,
            do:
              {used |> MapSet.put(p.term) |> MapSet.put(q.term),
               State.fact(state, Term.equal(p.term, q.term)), session},
            else: {used, state, session}
        end
      end)

    {state, session}
  end

  defp made(state, side) do
    for({^side, value, arity} <- Enum.reverse(state.made), do: {value, arity})
    |> Enum.uniq()
    |> Enum.with_index()
  end

  # The functions made inside are paired first, for the same unknown arguments.
  defp same_function?(state, {p, q, arity}, session, depth) do
    {arguments, state} =
      inputs(%{state | made: []}, {nil, nil, nil, arity}, nil, %{inputs: :any})

    {one, state} = run(state, :new, state.module, &Call.value(&1, p, arguments))
    {two, state} = run(state, :old, state.module, &Call.value(&1, q, arguments))
    {state, session} = pair_functions(state, session, depth + 1)
    {outcome, session} = ask(session, state, same_outcome(one, two))
    {outcome == :proved, session}
  catch
    {:sequent, :out_of_fuel} -> {false, session}
  end

  # -- What an answer leans on -------------------------------------------------------------------

  # A function that was not edited behaves the same when the changed functions that it leads to do. So an answer leans
  # on those, and not on what lies in between.
  @doc "The changed functions that a function leads to. That is the function itself when it was edited."
  @spec changed_below(Program.t(), mfa()) :: [mfa()]
  def changed_below(program, function) do
    {found, _} = changed_below(program, function, {[], MapSet.new()})
    found
  end

  defp changed_below(program, {module, name, arity} = function, {found, seen}) do
    both = for side <- [:new, :old], do: {side, module, name, arity}

    cond do
      function in seen ->
        {found, seen}

      not Enum.all?(both, &Program.defined?(program, &1)) or Identity.edited?(program, function) ->
        {[function | found], MapSet.put(seen, function)}

      true ->
        {_, calls} = Identity.text(program, hd(both))

        changed =
          for {_, module, name, arity} <- calls,
              changed?(program, {module, name, arity}),
              do: {module, name, arity}

        Enum.reduce(changed, {found, MapSet.put(seen, function)}, &changed_below(program, &1, &2))
    end
  end

  defp changed?(program, {module, name, arity}) do
    [new, old] = for side <- [:new, :old], do: Identity.of(program, {side, module, name, arity})
    new != old
  end
end
