defmodule Sequent.Facts do
  @moduledoc """
  Facts about how functions go together, found and proved while a claim is open.

  Some claims need more than the code of the functions in them. That `rev(rev(xs))` is `xs` follows from how `rev` treats
  `xs ++ [x]`, and nobody has said that. `Sequent.Facts.Search` finds such equations by running the functions. Here each of
  them is proved like a law, with the help of those that were proved before it. Then the claim gets another try.

  ## Using a fact

  A fact holds for all values, but the engine is not told so. A sentence about all values makes it search without end.
  Instead a fact is said for those values for which one of its sides already stands in the question. For
  `rev(x ++ y) == rev(y) ++ rev(x)` that is wherever `rev` is called with the result of `++`. This may miss a use. It never
  says anything that was not proved.

  Whatever a proof of a fact leans on, the claim that uses the fact leans on too.
  """

  alias Sequent.Calls
  alias Sequent.Claim
  alias Sequent.Engine.Session
  alias Sequent.Facts.Search
  alias Sequent.Goal
  alias Sequent.Induction
  alias Sequent.Models
  alias Sequent.Program
  alias Sequent.Purity
  alias Sequent.Reader
  alias Sequent.State
  alias Sequent.Term
  alias Sequent.Twin
  alias Sequent.Types.Form
  alias Sequent.Value

  @enforce_keys [:goal, :sides]
  defstruct [:goal, :sides, :equation, :state, given?: false]

  @typedoc """
  A claim that may be used, the expressions by which a use of it is recognised, and what was read for its proof. It is an
  equation that was found, or a law that was given with `uses:`.
  """
  @type t :: %__MODULE__{
          goal: Goal.t(),
          sides: [Search.expression()],
          equation: Search.equation() | nil,
          state: State.t() | nil,
          given?: boolean()
        }

  # So many functions are looked at together, and so often the equations that are open are tried again.
  @most_functions 5
  @most_lists 2
  @passes 3
  # After so many of them the claim is tried again, and each question about a fact has this counted limit.
  @at_once 5
  # Then it stops. Whoever waits for an answer should also get one when there is no proof.
  @most_questions 600
  @steps 50_000
  # A use of a fact can make another one possible. So many rounds of that are gone through, and so many uses are said
  # in each.
  @rounds 2
  @most_uses 12
  # So many calls of a law are looked at to recognise a use of it.
  @most_sides 4
  # Values that may be the same as another one, when a use is looked for.
  @most_same 8

  @doc """
  Looks for a proof as `Sequent.Induction.prove/4` does. When there is none, facts are looked for, and it is tried again.

  Further options: `:peer`, the `Sequent.Peer` in which functions are run; and `:facts`, those that are there already, see
  `law/3`.
  """
  @spec prove(Program.t(), Goal.t(), Claim.session(), keyword()) ::
          {{:proved, Induction.way(), State.t()} | {:open, State.t() | nil} | :empty,
           Claim.session()}
  def prove(program, goal, session, opts \\ []) do
    {peer, opts} = Keyword.pop(opts, :peer)

    case Induction.prove(program, goal, session, opts) do
      {{:open, _} = open, session} ->
        # What a function ensures may not come in through a fact either.
        distrusted = List.wrap(goal.function) ++ Keyword.get(opts, :distrusted_ensures, [])
        opts = opts |> Keyword.delete(:facts) |> Keyword.put(:distrusted_ensures, distrusted)
        context = %{program: program, goal: goal, opts: opts, open: open, start: session.asked}
        %{first: first, later: later} = claims(program, goal, peer)

        start = %{
          now: first,
          later: later,
          left: [],
          facts: Keyword.get(opts, :facts, []),
          before: [],
          known: [],
          passes: @passes
        }

        search(context, start, session)

      done ->
        done
    end
  end

  # Goes through the claims a few at a time. A fact that helps is often among the first, so the goal gets a try whenever
  # there are new ones. Claims that are still open get another try once more is known.
  defp search(context, search, session) do
    cond do
      session.asked - context.start > @most_questions ->
        {context.open, session}

      search.now != [] ->
        {claims, rest} = Enum.split(search.now, @at_once)
        {found, session} = settle(context, claims, %{search | now: rest}, session)

        if found.facts == search.facts,
          do: search(context, found, session),
          else: attempt(context, found, session)

      search.passes > 1 and (search.later != [] or search.facts != search.before) ->
        now = search.later ++ Enum.reverse(search.left)
        more = %{now: now, later: [], left: [], before: search.facts, passes: search.passes - 1}
        search(context, Map.merge(search, more), session)

      true ->
        {context.open, session}
    end
  end

  # Which of some claims are facts, given those that are known. No certificate is asked for yet: few facts are ever used.
  defp settle(context, claims, search, session) do
    Enum.reduce(claims, {search, session}, fn claim, {search, session} ->
      if Search.follows?(claim.equation, search.known) do
        {search, session}
      else
        {result, session} = prove_fact(context, claim, search, session)
        {learned(search, claim, result), session}
      end
    end)
  end

  # The first time a claim is tried without any facts, too. Each one that is said makes the question larger, and what does
  # not need them is sometimes out of reach with them.
  defp prove_fact(context, claim, search, session) do
    opts = [steps: @steps, certificate: :later, depths: [1]] ++ context.opts
    again? = search.passes < @passes
    try_with = if again?, do: [search.facts], else: Enum.uniq([[], search.facts])

    Enum.reduce_while(try_with, {nil, session}, fn facts, {_, session} ->
      session = Session.sparing(session)
      opts = [{:facts, facts} | opts]
      {result, session} = Induction.prove(context.program, claim.goal, session, opts)
      {if(elem(result, 0) == :open, do: :cont, else: :halt), {result, session}}
    end)
  end

  # What follows from the code or from other facts is not said again. The engine sees that by itself.
  defp learned(search, claim, result) do
    case result do
      {:proved, :direct, _} ->
        %{search | known: [claim.equation | search.known]}

      {:proved, _, state} ->
        facts = [%{claim | state: state} | search.facts]
        %{search | facts: facts, known: [claim.equation | search.known]}

      _ ->
        %{search | left: [claim | search.left]}
    end
  end

  # The proof of the goal counts once each fact that it leans on has a certificate, and those that these lean on.
  defp attempt(context, search, session) do
    opts = [{:facts, search.facts} | context.opts]

    case Induction.prove(context.program, context.goal, Session.sparing(session), opts) do
      {{:open, _}, session} ->
        search(context, search, session)

      {{:proved, _, state}, session} = done ->
        outcomes = state |> used() |> Enum.map(&certified(session, &1))

        if Enum.all?(outcomes, &(&1 == :proved)),
          do: done,
          else: {context.open, Enum.reduce(outcomes, session, &Session.note(&2, &1))}

      done ->
        done
    end
  end

  @doc "The facts that a proof uses, directly and through other facts."
  @spec used(State.t()) :: [t()]
  def used(state) do
    # A law that was given has an answer of its own.
    direct = Enum.reject(state.equations.facts, & &1.given?)
    Enum.uniq_by(direct ++ Enum.flat_map(direct, &used(&1.state)), & &1.goal.clauses)
  end

  defp certified(session, fact),
    do: Claim.certified(session, fact.state, fact.state.equations.asked)

  # -- Laws that use other laws ------------------------------------------------------------------

  @doc """
  A law for use in the proof of another one. `state` is what was read for its proof. Without a proof it is `nil`, and what
  is built on the law then leans on it.

  A use of a law is recognised by a call that mentions all of its variables, of a function that calls itself. A law without
  such a call gives `:error`.
  """
  @spec law(Program.t(), Goal.t(), State.t() | nil) :: {:ok, t()} | :error
  def law(program, goal, state) do
    [{_, patterns, _, body} | _] = goal.clauses
    places = patterns |> Enum.map(&Reader.variable/1) |> Enum.with_index() |> Map.new()
    context = %{program: program, module: goal.module, places: places}

    sides =
      for expression <- body |> last() |> calls_in(context),
          length(variables(expression)) == length(goal.types),
          uniq: true,
          do: expression

    {:law, law} = goal.claim
    state = state || put_in(State.new(program).equations.laws, [law])

    if sides == [],
      do: :error,
      else:
        {:ok,
         %__MODULE__{goal: goal, sides: Enum.take(sides, @most_sides), state: state, given?: true}}
  end

  defp last({:__block__, _, expressions}), do: List.last(expressions)
  defp last(expression), do: expression

  # All calls, outer ones first, as far as they consist of nothing but calls, variables and data.
  defp calls_in(code, context) do
    own =
      case expression(code, context) do
        {:ok, {{_, _, _, _}, _} = call} -> [call]
        _ -> []
      end

    own ++ Enum.flat_map(parts(code), &calls_in(&1, context))
  end

  defp parts({{:., _, _}, _, arguments}), do: arguments
  defp parts({name, _, arguments}) when is_atom(name) and is_list(arguments), do: arguments
  defp parts({left, right}), do: [left, right]
  defp parts(list) when is_list(list), do: list
  defp parts(_), do: []

  defp expression({:{}, _, elements}, context), do: built(:tuple, elements, context)
  defp expression({left, right}, context), do: built(:tuple, [left, right], context)
  defp expression([], _), do: {:ok, {:literal, []}}
  defp expression([{:|, _, [head, tail]}], context), do: built(:cons, [head, tail], context)
  defp expression([head | tail], context), do: built(:cons, [head, tail], context)

  defp expression({{:., _, [module, name]}, _, arguments}, context)
       when is_atom(module) and is_atom(name) do
    side = Program.side_of(context.program, :new, module)
    called({side, module, name, length(arguments)}, arguments, context)
  end

  defp expression({name, _, arguments} = code, context)
       when is_atom(name) and is_list(arguments) do
    if Macro.special_form?(name, length(arguments)) or name in [:__block__, :->],
      do: {:error, code},
      else: called({:new, context.module, name, length(arguments)}, arguments, context)
  end

  defp expression({name, _, scope} = variable, context) when is_atom(name) and is_atom(scope) do
    case Map.fetch(context.places, Reader.variable(variable)) do
      {:ok, place} -> {:ok, {:var, 0, place}}
      :error -> {:error, variable}
    end
  end

  defp expression(literal, _) when is_atom(literal) or is_number(literal) or is_binary(literal),
    do: {:ok, {:literal, literal}}

  defp expression(other, _), do: {:error, other}

  # Only calls of functions that go through a value stand in a question. Others are opened, or are understood by the engine.
  defp called({_, module, name, arity} = function, arguments, context) do
    if Models.for({module, name, arity}) != nil or Calls.recursive?(context.program, function),
      do: built(function, arguments, context),
      else: {:error, function}
  end

  defp built(operator, arguments, context) do
    parts = Enum.map(arguments, &expression(&1, context))

    if Enum.all?(parts, &match?({:ok, _}, &1)),
      do: {:ok, {operator, Enum.map(parts, &elem(&1, 1))}},
      else: {:error, arguments}
  end

  # -- From functions to claims ------------------------------------------------------------------

  defp claims(program, goal, peer) do
    subjects = subjects(program, goal)

    key =
      {:equations, goal.module,
       for(subject <- subjects, do: {subject.function, length(subject.types)})}

    program
    |> Program.remember(key, fn -> Search.equations(program, subjects, peer) end)
    |> Map.new(fn {place, equations} -> {place, Enum.map(equations, &claim(&1, goal.module))} end)
  end

  @doc """
  The recursive functions that a claim is about, directly or through other functions, with their types. Some functions of the
  library are among them, such as `++` and `length`.
  """
  @spec subjects(Program.t(), Goal.t()) :: [Search.subject()]
  def subjects(program, goal) do
    code = for {_, _, guards, body} <- goal.clauses, do: [guards, body]
    called = program |> Calls.in_code(:new, goal.module, code) |> Enum.reverse()
    first = for {module, name, arity} <- called, do: {:new, module, name, arity}

    near = nearest(program, Enum.uniq(List.wrap(goal.function) ++ first), [])
    own = for function <- near, subject <- subject(program, function), do: subject
    lists = lists(program, goal.types ++ Enum.flat_map(own, & &1.types))

    library =
      for function <- near,
          list <- lists,
          subject <- library(program, function, list),
          do: subject

    Enum.take(own ++ library, @most_functions)
  end

  # The lists that a claim is about. A function of the library takes lists of anything, and is looked at for each of these.
  defp lists(program, types) do
    for(type <- types, {:list, element, _} <- [Form.of(program, type)], do: {type, element})
    |> Enum.uniq_by(fn {_, element} -> Form.key(program, element) end)
    |> Enum.take(@most_lists)
    |> Enum.map(fn {_, element} -> {{:form, {:list, element, false}}, element} end)
  end

  # Functions of the library that stand in many claims, with what they take and give. Those that take a function are not
  # among them.
  @library %{
    {:erlang, :++, 2} => {[:list, :list], :list},
    {:erlang, :length, 1} => {[:list], :natural},
    {:lists, :reverse, 1} => {[:list], :list},
    {Enum, :concat, 2} => {[:list, :list], :list},
    {Enum, :count, 1} => {[:list], :natural},
    {Enum, :reverse, 1} => {[:list], :list},
    {Enum, :sum, 1} => {[:integers], :integer}
  }

  defp library(program, {_, module, name, arity} = function, {list, element}) do
    integers? = match?({:integer, _, _}, Form.of(program, element))

    known = %{
      list: list,
      integers: if(integers?, do: list),
      natural: {:form, {:integer, 0, nil}},
      integer: {:form, {:integer, nil, nil}}
    }

    with {parts, result} <- @library[{module, name, arity}],
         types = Enum.map(parts, &known[&1]),
         true <- nil not in types do
      [%{function: function, run: {module, name}, types: types, result: known[result]}]
    else
      _ -> []
    end
  end

  # So many functions are looked through on the way.
  @most_seen 60

  defp nearest(_, [], seen), do: Enum.reverse(seen)
  defp nearest(_, _, seen) when length(seen) > @most_seen, do: Enum.reverse(seen)

  defp nearest(program, [function | rest], seen) do
    if function in seen do
      nearest(program, rest, seen)
    else
      {_, module, _, _} = function
      calls = if Program.own?(program, module), do: Calls.of(program, function) || [], else: []
      next = for {module, name, arity} <- Enum.reverse(calls), do: {:new, module, name, arity}
      nearest(program, rest ++ next, [function | seen])
    end
  end

  defp subject(program, {_, module, name, _} = function) do
    with true <- Program.own?(program, module) and Calls.recursive?(program, function),
         true <- Purity.pure?(program, function),
         [{types, result, bounds}] <- Program.signatures(program, function),
         false <- Calls.mentions_function?([result | types]),
         run when run != nil <- runnable(program, function) do
      scope = Form.scope(:new, module, bounds)

      [
        %{
          function: function,
          run: {run, name},
          types: Enum.map(types, &{&1, scope}),
          result: {result, scope}
        }
      ]
    else
      _ -> []
    end
  end

  defp runnable(program, {_, module, _, _} = function),
    do: if(Program.public?(program, function), do: module, else: Twin.of(program, module))

  @names ~w(x y z u v w a b c d e f)a

  defp claim({a, b, types} = equation, module) do
    names = Enum.take(@names, length(types))
    variables = for {name, at} <- Enum.with_index(names), do: {name, [version: at], nil}
    body = {{:., [], [:erlang, :"=:="]}, [], [code(a, variables), code(b, variables)]}

    goal = %Goal{
      claim: {:fact, {module, :fact, length(types)}},
      module: module,
      types: types,
      requires: [],
      body: {:new, module, :fact, length(types)},
      clauses: [{[], variables, [], body}],
      names: Enum.map(names, &Atom.to_string/1)
    }

    sides =
      for side <- [a, b], recognised?(side), length(variables(side)) == length(types), do: side

    %__MODULE__{goal: goal, sides: sides, equation: equation}
  end

  # A side is recognised by the call that it starts with. Sums are not looked at.
  defp recognised?({operator, _} = side) when is_tuple(operator), do: not sum?(side)
  defp recognised?(_), do: false

  defp sum?({:+, _}), do: true
  defp sum?({:literal, _}), do: false
  defp sum?({_, arguments}), do: Enum.any?(arguments, &sum?/1)
  defp sum?(_), do: false

  defp variables({:var, _, number}), do: [number]
  defp variables({:literal, _}), do: []
  defp variables({_, arguments}), do: arguments |> Enum.flat_map(&variables/1) |> Enum.uniq()

  defp code({:var, _, number}, variables), do: Enum.at(variables, number)
  defp code({:literal, literal}, _), do: literal

  defp code({operator, arguments}, variables) do
    arguments = Enum.map(arguments, &code(&1, variables))

    case {operator, arguments} do
      {:cons, [head, tail]} -> [{:|, [], [head, tail]}]
      {:tuple, arguments} -> {:{}, [], arguments}
      {:+, arguments} -> {{:., [], [:erlang, :+]}, [], arguments}
      {{_, module, name, _}, arguments} -> {{:., [], [module, name]}, [], arguments}
    end
  end

  # -- Saying them -------------------------------------------------------------------------------

  @doc "Says facts about the values that stand in a question."
  @spec say(State.t(), [t()]) :: State.t()
  def say(state, []), do: state
  def say(state, facts), do: say(state, facts, %{}, @rounds)

  defp say(state, _, _, 0), do: state

  defp say(state, facts, said, rounds) do
    index = index(state)

    # The best use of each fact comes first, then the second best of each. Otherwise a fact that fits everywhere, such as
    # `(x ++ y) ++ z == x ++ (y ++ z)`, would leave no room for the one that is needed.
    uses =
      facts
      |> Enum.reverse()
      |> Enum.flat_map(fn fact -> fact |> uses(index) |> best(said) |> Enum.with_index() end)
      |> Enum.sort_by(fn {use, rank} -> {rank, use.steps, use.size} end)
      |> Enum.take(@most_uses)
      |> Enum.map(&elem(&1, 0))

    state = Enum.reduce(uses, state, &use_fact(&2, &1.fact, &1.values))

    if uses == [],
      do: state,
      else: say(state, facts, Map.merge(said, Map.new(uses, &{&1.key, true})), rounds - 1)
  catch
    {:sequent, :out_of_fuel} -> state
  end

  # The closest uses come first: those that were found without going from one value to another.
  defp best(uses, said) do
    uses
    |> Enum.reject(&is_map_key(said, &1.key))
    |> Enum.sort_by(&{&1.steps, &1.size})
    |> Enum.uniq_by(& &1.key)
    |> Enum.take(@most_uses)
  end

  # The values for which a fact can be used.
  defp uses(fact, index) do
    for {operator, patterns} <- fact.sides,
        {^operator, arguments, _} <- index.calls,
        bound <- all_match(patterns, arguments, %{steps: 0}, index) do
      values = for at <- 0..(length(fact.goal.types) - 1)//1, do: Map.fetch!(bound, at)
      terms = Enum.map(values, & &1.term)

      %{
        fact: fact,
        values: values,
        key: {fact.goal.clauses, terms},
        steps: bound.steps,
        size: Enum.sum_by(terms, &Term.size/1)
      }
    end
  end

  defp use_fact(state, fact, values) do
    {fits, state} = Goal.fits(state, fact.goal, values)
    {reading, state} = Goal.read(state, fact.goal, values, fits)
    claim = Term.all([reading.returns, reading.holds])
    allowed = Term.all([fits, reading.given])
    state = State.fact(state, Term.any([Term.negate(allowed), claim]))
    leaned = fact.state
    ensured = Enum.uniq(leaned.equations.ensured ++ state.equations.ensured)
    laws = Enum.uniq(leaned.equations.laws ++ state.equations.laws)
    facts = Enum.uniq_by([fact | state.equations.facts], & &1.goal.clauses)

    %{
      state
      | trusted: MapSet.union(state.trusted, leaned.trusted),
        ends: MapSet.union(state.ends, leaned.ends),
        walks: MapSet.union(state.walks, leaned.walks),
        equations: %{state.equations | ensured: ensured, facts: facts, laws: laws}
    }
  end

  # The calls that stand in a question, in a fixed order, and the same by what they return.
  defp index(state) do
    calls =
      for {{function, _}, call} <- Enum.sort_by(state.equations.read, &elem(&1, 0)),
          do: {function, call.arguments, call.value.term}

    %{
      calls: calls,
      by_value: Enum.group_by(calls, &elem(&1, 2)),
      same: state.equations.same
    }
  end

  # What the variables of some patterns stand for, and how far that was looked for: how often a value was replaced by one
  # that may be the same.
  defp all_match([], [], bound, _), do: [bound]

  defp all_match([pattern | patterns], [value | values], bound, index) do
    bounds =
      for bound <- match(pattern, value, bound, index),
          bound <- all_match(patterns, values, bound, index),
          do: bound

    Enum.uniq_by(bounds, &Value.only_terms/1)
  end

  defp match({:var, _, number}, value, bound, index) do
    case bound do
      %{^number => other} ->
        for {found, steps} <- same(value, index),
            found.term == other.term,
            do: further(bound, steps)

      _ ->
        [Map.put(bound, number, value)]
    end
  end

  defp match(pattern, value, bound, index) do
    bounds =
      for {found, steps} <- same(value, index),
          bound <- shape(pattern, found, further(bound, steps), index),
          do: bound

    Enum.uniq_by(bounds, &Value.only_terms/1)
  end

  defp further(bound, steps), do: %{bound | steps: bound.steps + steps}

  defp shape({:literal, literal}, %Value{known: {:literal, literal}}, bound, _), do: [bound]

  defp shape({:cons, patterns}, %Value{known: {:cons, head, tail}}, bound, index),
    do: all_match(patterns, [head, tail], bound, index)

  defp shape({:tuple, patterns}, %Value{known: {:tuple, values}}, bound, index)
       when length(patterns) == length(values),
       do: all_match(patterns, values, bound, index)

  defp shape({operator, patterns}, value, bound, index) when is_tuple(operator) do
    for {^operator, arguments, _} <- Map.get(index.by_value, value.term, []),
        bound <- all_match(patterns, arguments, bound, index),
        do: bound
  end

  defp shape(_, _, _, _), do: []

  # The value, and those with which it was compared or from which it was read, each with the number of steps to get there.
  defp same(value, index), do: same([{value, 0}], [], index)

  defp same([], found, _), do: Enum.reverse(found)
  defp same(_, found, _) when length(found) == @most_same, do: Enum.reverse(found)

  defp same([{value, steps} | rest], found, index) do
    if Enum.any?(found, fn {other, _} -> other.term == value.term end) do
      same(rest, found, index)
    else
      next = for other <- Map.get(index.same, value.term, []), do: {other, steps + 1}
      same(rest ++ next, [{value, steps} | found], index)
    end
  end
end
