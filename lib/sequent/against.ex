defmodule Sequent.Against do
  @moduledoc """
  Compares two versions of a program, function by function.

  Each edited function is read twice, once from each version, for the same unknown arguments. The claim is that both
  give the same value and ask the outside world the same things in the same order, or that both do not return.

  While one function is compared, calls to other edited functions are taken to behave the same in both versions. An
  answer that needed this counts only if those functions are proved too. This is sound by induction on how
  deep the calls go, and says nothing about a loop that no longer ends.

  A function is tried in several ways, the most general first. See `ways/0`.
  """

  alias Sequent.Answer
  alias Sequent.Calls
  alias Sequent.Engine
  alias Sequent.Engine.Session
  alias Sequent.Eval.Call
  alias Sequent.Generate
  alias Sequent.Identity
  alias Sequent.Peer
  alias Sequent.Problem
  alias Sequent.Program
  alias Sequent.Purity
  alias Sequent.Shapes
  alias Sequent.Specs
  alias Sequent.State
  alias Sequent.Sweep
  alias Sequent.Term
  alias Sequent.Types
  alias Sequent.Types.Form
  alias Sequent.Types.Member
  alias Sequent.Value

  @typedoc """
  What was assumed while two functions were compared:

    * `inputs` - `:any`, or only those that both `@spec`s allow;
    * `assume` - which edited functions behave the same: all of them, only the function itself, or none;
    * `trust_specs` - were `@spec`s of the project believed?
    * `read_packages` - was the code of functions outside of the project read? When both versions make the same calls, their
      names are enough, and not reading them is much faster.
  """
  @type way :: %{
          inputs: :any | :spec,
          assume: :edited | :itself | :nothing,
          trust_specs: boolean(),
          read_packages: boolean()
        }

  @typedoc "What changed between the versions."
  @type changes :: %{
          edited: [mfa()],
          added: [mfa()],
          removed: [mfa()],
          specs: [mfa()],
          unreadable: [module()]
        }

  # Two helpers are compared when one of them took the place of the other. A large change has many such pairs.
  @most_pairs 120
  # Two anonymous functions are compared when they are made at about the same step.
  @near 3
  # Functions inside functions are compared down to this level.
  @deepest_function 2
  # After this many questions that ran out of steps, a function is left open. On the history set no proof was ever found
  # after the first one, and each of them takes about half a second.
  @exhausted 2
  # Smaller inputs are tried this many at a time, because the second VM has to change versions for each batch.
  @together 40

  @ways (for inputs <- [:any, :spec],
             {assume, trust_specs, read_packages} <- [
               {:edited, false, false},
               {:edited, false, true},
               {:edited, true, true},
               {:itself, false, true},
               {:itself, true, true}
             ] do
           %{
             inputs: inputs,
             assume: assume,
             trust_specs: trust_specs,
             read_packages: read_packages
           }
         end)

  @doc "The ways in which a function is tried, in order."
  @spec ways() :: [way()]
  def ways, do: @ways

  # -- What changed ------------------------------------------------------------------------------

  @doc """
  Lists what changed. Only functions whose own text changed count as edited, not all those that call them.

  `unreadable` lists the modules whose machine code changed although there is no code to read, such as a module that
  is written in Erlang. Nothing can be said about those.
  """
  @spec changes(Program.t()) :: changes()
  def changes(program) do
    {new, old} = {functions(program, :new), functions(program, :old)}
    both = MapSet.intersection(new, old)
    exported = fn side, set -> Enum.filter(set, &exported?(program, side, &1)) end

    %{
      edited:
        both |> Enum.filter(&Identity.edited?(program, &1)) |> without_builders() |> Enum.sort(),
      added: :new |> exported.(MapSet.difference(new, old)) |> Enum.sort(),
      removed: :old |> exported.(MapSet.difference(old, new)) |> Enum.sort(),
      specs: both |> Enum.filter(&spec_changed?(program, &1)) |> Enum.sort(),
      unreadable: Enum.filter(Program.modules(program, :new), &unreadable?(program, &1))
    }
  end

  # `__struct__/1` repeats the defaults, so it changes whenever `__struct__/0` does.
  defp without_builders(edited) do
    structs = for {module, :__struct__, 0} <- edited, do: {module, :__struct__, 1}
    edited -- structs
  end

  defp unreadable?(program, module) do
    problems = for side <- [:new, :old], do: Program.problem(program, side, module)

    :not_in_version not in problems and problems != [nil, nil] and
      not Program.same_code?(program, module)
  end

  @doc "The modules in which some function has another text, or that only one version has."
  @spec changed_modules(Program.t()) :: [module()]
  def changed_modules(program) do
    [new, old] = for side <- [:new, :old], do: Program.modules(program, side)

    Enum.filter(Enum.uniq(new ++ old), fn module ->
      names = for side <- [:new, :old], do: Program.functions(program, side, module)

      unreadable?(program, module) or match?([same, same], names) == false or
        Enum.any?(hd(names), fn {name, arity} ->
          Identity.edited?(program, {module, name, arity})
        end)
    end)
  end

  defp functions(program, side) do
    for module <- Program.modules(program, side),
        {name, arity} <- Program.functions(program, side, module),
        into: MapSet.new(),
        do: {module, name, arity}
  end

  defp exported?(program, side, {module, name, arity}),
    do: MapSet.member?(Program.exports(program, side, module), {name, arity})

  defp spec_changed?(program, {module, name, arity}) do
    [new, old] =
      for side <- [:new, :old], do: Program.signatures(program, {side, module, name, arity})

    without_positions(new) !== without_positions(old)
  end

  # The second element of a type is its position.
  defp without_positions(type)
       when is_tuple(type) and tuple_size(type) >= 2 and is_atom(elem(type, 0)) do
    type |> Tuple.to_list() |> List.delete_at(1) |> Enum.map(&without_positions/1)
  end

  defp without_positions(type) when is_tuple(type),
    do: type |> Tuple.to_list() |> Enum.map(&without_positions/1)

  defp without_positions(type) when is_list(type), do: Enum.map(type, &without_positions/1)

  defp without_positions(type) when is_map(type),
    do: Map.new(type, fn {key, value} -> {key, without_positions(value)} end)

  defp without_positions(type), do: type

  # -- Comparing ---------------------------------------------------------------------------------

  @doc """
  Compares edited functions. Every answer has the claim `{:same, function}`, and `detail` says for which inputs it holds.

  | Verdict | Meaning |
  |---------|---------|
  | `:proved` | same |
  | `:proved_if` | same, if the listed functions keep their `@spec`s or behave the same |
  | `:refuted` | different, with an example |
  | `:unknown` | open |

  With `:peer`, a running `Sequent.Peer`, both versions are run first. Without it no function is run, and nothing is
  ever `:refuted`. Other options: `:runs`, how often each function is run, 400 by default; and those of
  `Sequent.Engine.map/3`.
  """
  @spec run(Program.t(), [mfa()], keyword()) :: {:ok, [Answer.t()]} | {:error, term()}
  def run(program, edited, opts \\ []) do
    Identity.index(program)
    trials = trials(program, edited, opts)

    different =
      for {function, %{example: %{}} = trial} <- trials, do: different(program, function, trial)

    rest = edited -- Enum.map(different, &elem(&1.claim, 1))

    with {:ok, aliases} <- replaced_helpers(program, rest, opts),
         :ok <- if(aliases == %{}, do: :ok, else: Identity.index(program, aliases)),
         {:ok, first} <- each(rest, opts, &try_ways(program, &1, @ways, &2)),
         {:ok, second} <- again(program, first, opts),
         {:ok, kept} <- settle_specs(program, second, opts) do
      answers = finish(program, second, kept)
      runs = Map.new(trials, fn {function, trial} -> {function, trial.runs} end)
      counted = Enum.map(answers, &%{&1 | runs: runs[elem(&1.claim, 1)]})
      {:ok, Enum.sort_by(different ++ counted, & &1.claim)}
    end
  end

  # -- Running both versions ---------------------------------------------------------------------

  defp different(program, function, trial) do
    %{base(program, function) | verdict: :refuted, example: trial.example, runs: trial.runs}
  end

  # Only a function that is pure in both versions is run.
  defp trials(program, edited, opts) do
    peer = opts[:peer]
    count = Keyword.get(opts, :runs, 400)

    work =
      for {module, name, arity} = function <- if(peer, do: edited, else: []),
          Enum.all?([:new, :old], &Purity.pure?(program, {&1, module, name, arity})),
          {types, inputs} = inputs_for(program, function, count),
          inputs != [],
          do: {function, types, inputs}

    reachable = both_sides(for {function, _, _} <- work, do: function)

    results =
      if work == [] do
        []
      else
        inputs = for {function, _, inputs} <- work, do: {function, inputs}
        Peer.both(peer, inputs, Calls.modules(program, reachable))
      end

    for {{function, types, inputs}, pairs} <- Enum.zip(work, results) do
      returned = Enum.count(pairs, &match?({{:returned, _}, {:returned, _}}, &1))

      {function,
       %{
         runs: %{tried: length(pairs), returned: returned},
         example: example(program, peer, function, types, Enum.zip(inputs, pairs))
       }}
    end
  end

  defp both_sides(functions),
    do:
      for(
        {module, name, arity} <- functions,
        side <- [:new, :old],
        do: {side, module, name, arity}
      )

  defp example(program, peer, function, types, tried) do
    with {arguments, _} <- Enum.find(tried, fn {_, pair} -> Peer.differ?(pair) end) do
      reachable = Calls.modules(program, both_sides([function]))

      first_failing = fn candidates ->
        [pairs] = Peer.both(peer, [{function, candidates}], reachable)
        Enum.find_index(pairs, &Peer.differ?/1)
      end

      search = &Generate.first_of(&1, @together, first_failing)
      smallest = Generate.shrink_with(program, types, arguments, search)
      [[{now, before}]] = Peer.both(peer, [{function, [smallest]}], reachable)
      %{arguments: smallest, outcome: now, before: before}
    end
  end

  # With a `@spec` in both versions, inputs that both allow. Otherwise what the code of both seems to expect.
  defp inputs_for(program, {module, name, arity} = function, count) do
    sides = for side <- [:new, :old], do: {side, module, name, arity}

    literals =
      sides
      |> Enum.map(&Generate.literals(program, &1))
      |> Enum.reduce(&Map.merge(&1, &2, fn _, a, b -> Enum.uniq(a ++ b) end))

    options = [seed: function, count: count, literals: literals]

    if both_have_specs?(program, function),
      do: allowed_by_specs(program, sides, options),
      else: expected_by_code(program, sides, options)
  end

  defp allowed_by_specs(program, sides, options) do
    [types, old_types] = Enum.map(sides, &argument_types(program, &1))

    allowed? = fn arguments ->
      arguments
      |> Enum.zip(old_types)
      |> Enum.all?(fn {value, type} -> Member.of?(program, value, type) == true end)
    end

    case Generate.values(program, types, options) do
      {:ok, inputs} -> {types, Enum.filter(inputs, allowed?)}
      {:error, _} -> {types, []}
    end
  end

  defp expected_by_code(program, [{_, _, _, arity} | _] = sides, options) do
    case Generate.values(program, [Shapes.of(program, sides)], options) do
      {:ok, inputs} ->
        inputs = Enum.map(inputs, fn [arguments] -> Tuple.to_list(arguments) end)
        {List.duplicate({:form, :any}, arity), inputs}

      {:error, _} ->
        {[], []}
    end
  end

  defp argument_types(program, {side, module, _, _} = function) do
    [{types, _, bounds}] = Program.signatures(program, function)
    Enum.map(types, &{&1, Form.scope(side, module, bounds)})
  end

  # -- Trying to prove it ------------------------------------------------------------------------

  defp each(functions, opts, fun) do
    Engine.map(functions, opts, fn function, session ->
      started = System.monotonic_time(:millisecond)
      {answer, session} = fun.(function, session)
      time = System.monotonic_time(:millisecond) - started
      {%{answer | time: answer.time + time}, session}
    end)
  end

  # The first way that gives a proof. Without one, the first answer says best what is missing.
  defp try_ways(program, function, ways, session) do
    ways = Enum.reject(ways, &(&1.inputs == :spec and not both_have_specs?(program, function)))

    Enum.reduce_while(ways, {nil, Session.forgive(session)}, fn way, {first, session} ->
      {answer, session} = compare(program, function, way, session)

      cond do
        answer.verdict in [:proved, :proved_if] -> {:halt, {answer, session}}
        session.exhausted >= @exhausted -> {:halt, {first || answer, session}}
        true -> {:cont, {first || answer, session}}
      end
    end)
  end

  # An answer can lean on a function that turned out to be open. Then it is tried without that help.
  defp again(program, answers, opts) do
    same = same(answers)
    {weak, good} = Enum.split_with(answers, &leans_on_open?(&1, same))
    ways = Enum.filter(@ways, &(&1.assume == :itself))

    with {:ok, retried} <-
           each(weak, opts, fn answer, session ->
             {_, function} = answer.claim
             {strict, session} = try_ways(program, function, ways, session)
             better? = strict.verdict in [:proved, :proved_if]
             {if(better?, do: %{strict | time: answer.time}, else: answer), session}
           end) do
      {:ok, Enum.sort_by(good ++ retried, & &1.claim)}
    end
  end

  defp leans_on_open?(answer, same) do
    Enum.any?(answer.assumptions, fn
      {:same, function} -> not MapSet.member?(same, function)
      _ -> false
    end)
  end

  # The largest set of functions that are the same for every input when the others in it are.
  defp same(answers) do
    candidates =
      for %{verdict: verdict, detail: %{inputs: :any}} = answer
          when verdict in [:proved, :proved_if] <- answers,
          into: %{},
          do: {elem(answer.claim, 1), for({:same, function} <- answer.assumptions, do: function)}

    closed(candidates)
  end

  defp closed(candidates) do
    supported =
      Map.filter(candidates, fn {_, needs} -> Enum.all?(needs, &is_map_key(candidates, &1)) end)

    if map_size(supported) == map_size(candidates),
      do: candidates |> Map.keys() |> MapSet.new(),
      else: closed(supported)
  end

  # A `@spec` that was believed has to hold in both versions.
  defp settle_specs(program, answers, opts) do
    needed =
      for function <- Specs.needed(answers),
          side <- [:new, :old],
          do: Specs.on_side(program, side, function)

    Specs.settle(
      program,
      needed,
      %{},
      &Sweep.keep_specs(program, &1, Keyword.put(opts, :runs, 0))
    )
  end

  # An answer is free of conditions only if those that it leans on are.
  defp finish(program, answers, kept) do
    spec_kept? = fn function ->
      Enum.all?([:new, :old], &(Specs.on_side(program, &1, function) in kept))
    end

    answers =
      Enum.map(
        answers,
        &Specs.drop(&1, fn assumption ->
          match?({:spec, _}, assumption) and spec_kept?.(elem(assumption, 1))
        end)
      )

    free =
      Enum.filter(answers, fn answer -> Enum.all?(answer.assumptions, &match?({:same, _}, &1)) end)

    same = same(free)

    Enum.map(
      answers,
      &Specs.drop(&1, fn assumption ->
        match?({:same, _}, assumption) and elem(assumption, 1) in same
      end)
    )
  end

  # A function that was not edited behaves the same when the changed functions that it leads to do. So an answer leans
  # on those, and not on what lies in between.
  defp changed_below(program, function) do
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

  defp both_have_specs?(program, {module, name, arity}) do
    Enum.all?(
      [:new, :old],
      &(length(Program.signatures(program, {&1, module, name, arity})) == 1)
    )
  end

  # -- One comparison ----------------------------------------------------------------------------

  @doc "Compares one function in one way."
  @spec compare(Program.t(), mfa(), way(), Engine.Session.t()) :: {Answer.t(), Engine.Session.t()}
  def compare(program, {module, name, arity} = function, way, session) do
    {outcome, state, session} =
      equal(program, {:new, module, name, arity}, {:old, module, name, arity}, way, session)

    {answer(program, function, way, outcome, state), session}
  end

  defp base(program, {module, name, arity} = function) do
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
        assumptions = assumptions(state, function)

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

  defp assumptions(state, function) do
    leads_to = state.assumed |> Enum.flat_map(&changed_below(state.program, &1)) |> Enum.uniq()
    same = for other <- leads_to, other != function, do: {:same, other}

    specs =
      for {_, module, name, arity} <- state.trusted,
          uniq: true,
          do: {:spec, {module, name, arity}}

    Enum.sort(same) ++ Enum.sort(specs)
  end

  defp unknowns(nil), do: []

  defp unknowns(state),
    do: state.unknowns |> Enum.uniq() |> Enum.sort_by(&{&1.at.module, &1.at.line})

  # Asks whether a function of the new version behaves like one of the old version.
  defp equal(program, new, old, way, session) do
    {_, module, name, arity} = new
    assume = if way.assume == :itself, do: {:only, {module, name, arity}}, else: way.assume
    options = [repeatable: true, assume: assume, trust_specs: way.trust_specs]
    state = State.new(program, [read_packages: way.read_packages] ++ options)
    {arguments, state} = inputs(state, new, old, way)
    {one, state} = read(state, new, arguments)
    {two, state} = read(state, old, arguments)
    {state, session} = pair_functions(state, session)
    {outcome, session} = ask(session, state, same_outcome(one, two))
    {outcome, state, session}
  catch
    {:sequent, :out_of_fuel} -> {:budget, nil, session}
  end

  defp ask(session, _, true), do: {:proved, session}

  # No proof is looked for once too many questions about a function ran out of steps.
  defp ask(%{exhausted: count} = session, _, _) when count >= @exhausted, do: {:budget, session}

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
    types = argument_types(state.program, new)
    old_types = argument_types(state.program, old)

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

    {value, state} = fun.(start)
    {%{value: value, raised: state.raised, history: state.history}, state}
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

  # -- Helpers that were replaced ----------------------------------------------------------------

  # An edited function can stop calling one helper and start calling another. If the two do the same, they count as one
  # function from then on.
  defp replaced_helpers(program, edited, opts) do
    pairs =
      edited |> Enum.flat_map(&replaced(program, &1)) |> Enum.uniq() |> Enum.take(@most_pairs)

    # Nothing may be assumed here. What could be written down speaks about two versions of one function, not about these.
    way = %{inputs: :any, assume: :nothing, trust_specs: false, read_packages: true}

    with {:ok, found} <-
           Engine.map(pairs, opts, fn {old, new}, session ->
             {outcome, _, session} = equal(program, new, old, way, Session.forgive(session))
             {if(outcome == :proved, do: {old, new}), session}
           end) do
      # A helper has one replacement. Later ones for the same helper add nothing.
      {:ok, found |> Enum.reject(&is_nil/1) |> Enum.reverse() |> Map.new()}
    end
  end

  defp replaced(program, {module, name, arity}) do
    [new, old] =
      for side <- [:new, :old] do
        for {called, _, _} = call <- Calls.of(program, {side, module, name, arity}) || [],
            Program.modules(program, side) |> Enum.member?(called),
            do: call
      end

    for before <- old -- new,
        now <- new -- old,
        elem(before, 2) == elem(now, 2),
        {before, now} = {Specs.on_side(program, :old, before), Specs.on_side(program, :new, now)},
        Program.defined?(program, before) and Program.defined?(program, now),
        not Identity.shared?(program, Identity.of(program, before)),
        do: {before, now}
  end
end
