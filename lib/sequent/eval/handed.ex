defmodule Sequent.Eval.Handed do
  @moduledoc """
  What a function value does when it is called by code that is not read.

  `Enum.map(list, fn n -> half(n) end)` breaks the `@requires` of `half/1` when an element is not positive. Nothing raises then, and
  `Enum.map/2` itself is not read, so nobody would hear of it. Therefore such a function is read once, for arguments that it can get
  there. Only the calls that may break a condition are kept from this. Everything else about the function is said elsewhere.

  Nothing is done for a function that calls nothing with a `@requires`.
  """

  alias Sequent.Calls
  alias Sequent.Contract
  alias Sequent.Eval.Call
  alias Sequent.Primitives.Lists
  alias Sequent.Program
  alias Sequent.State
  alias Sequent.Term
  alias Sequent.Types
  alias Sequent.Types.Form
  alias Sequent.Value

  # Steps for reading one of them.
  @fuel 1_500

  # What a library function gives to the function that it gets, beside those in `Sequent.Primitives.Lists.walks/0`, which all give
  # an element. For each: where the collection is, where the function is, and what the function gets. A collection is given
  # first and a function last, or the other way round for `:lists`.
  @given %{
    {Enum, :chunk_by, 2} => {0, 1, [:element]},
    {Enum, :dedup_by, 2} => {0, 1, [:element]},
    {Enum, :flat_map_reduce, 3} => {0, 2, [:element, :any]},
    {Enum, :group_by, 3} => {0, 1, [:element]},
    {Enum, :into, 3} => {0, 2, [:element]},
    {Enum, :map_every, 3} => {0, 2, [:element]},
    {Enum, :map_join, 3} => {0, 2, [:element]},
    {Enum, :map_reduce, 3} => {0, 2, [:element, :any]},
    {Enum, :max_by, 4} => {0, 1, [:element]},
    {Enum, :min_by, 4} => {0, 1, [:element]},
    {Enum, :min_max_by, 4} => {0, 1, [:element]},
    {Enum, :reduce, 2} => {0, 1, [:element, :any]},
    {Enum, :reduce, 3} => {0, 2, [:element, :any]},
    {Enum, :reduce_while, 3} => {0, 2, [:element, :any]},
    {Enum, :scan, 2} => {0, 1, [:element, :any]},
    {Enum, :scan, 3} => {0, 2, [:element, :any]},
    {Enum, :sort, 2} => {0, 1, [:element, :element]},
    {Enum, :sort_by, 3} => {0, 1, [:element]},
    {Enum, :with_index, 2} => {0, 1, [:element, :any]},
    {Map, :new, 2} => {0, 1, [:element]},
    {MapSet, :new, 2} => {0, 1, [:element]},
    {:lists, :filtermap, 2} => {1, 0, [:element]},
    {:lists, :foldl, 3} => {2, 0, [:element, :any]},
    {:lists, :foldr, 3} => {2, 0, [:element, :any]},
    {:lists, :mapfoldl, 3} => {2, 0, [:element, :any]},
    {:lists, :mapfoldr, 3} => {2, 0, [:element, :any]},
    {:lists, :sort, 2} => {1, 0, [:element, :element]}
  }

  @doc "What library functions give to a function: where the collection is, where the function is, and what it gets. For tests."
  @spec given() :: %{mfa() => {non_neg_integer(), non_neg_integer(), [:element | :any]}}
  def given do
    for(
      {id, {collection, at, _}} when at != nil <- Lists.walks(),
      into: @given,
      do: {id, {collection, at, [:element]}}
    )
  end

  @doc "The functions among the arguments of a call that is not read, also those inside of a tuple, a list or a map."
  @spec over(State.t(), Program.function_id() | nil, [Value.t()]) :: State.t()
  def over(state, function, arguments) do
    if needed?(state) do
      arguments
      |> Enum.with_index()
      |> Enum.reduce(state, fn {argument, at}, state ->
        check(state, argument, &inputs(&1, function, arguments, at, &2))
      end)
    else
      state
    end
  end

  @doc "The functions in the result of a function. Whoever gets them can call them."
  @spec out(State.t(), Program.function_id(), Value.t(), Form.typed()) :: State.t()
  def out(state, {side, module, name, arity} = function, value, type) do
    if asking(state.program, side, {module, name, arity}) == [] do
      state
    else
      # A named function has no place of its own.
      [{meta, _, _, _} | _] = Program.clauses(state.program, function)
      checked = state |> State.at(meta) |> check(value, &declared(&1, type, &2))
      %{checked | line: state.line}
    end
  end

  @doc "A piece of code that is not followed, with the values that it takes from outside. Its own calls can get anything."
  @spec inside(State.t(), Macro.t(), [Value.t()]) :: State.t()
  def inside(state, code, taken) do
    if needed?(state) do
      %{program: program, side: side, module: module} = state

      program
      |> Calls.in_code(side, module, code)
      |> Enum.flat_map(&asking(program, side, &1))
      |> Enum.uniq()
      |> Enum.reduce(over(state, nil, taken), &perhaps(&2, &1))
    else
      state
    end
  end

  # All code that is read is reached from the function that the claim is about. Mostly none of it has a condition.
  defp needed?(%{stack: []}), do: true

  defp needed?(state) do
    {side, module, name, arity} = List.last(state.stack).function
    asking(state.program, side, {module, name, arity}) != []
  end

  # -- Reading one -------------------------------------------------------------------------------

  # What is said about the arguments of a value goes for the value itself, and not for a function somewhere inside of it.
  defp check(state, value, inputs) do
    Enum.reduce(functions([value]), state, fn handed, state ->
      case asked_by(state, handed) do
        [] ->
          state

        asking ->
          read(state, handed, if(handed == value, do: inputs, else: &anything/2)) ||
            Enum.reduce(asking, state, &perhaps(&2, &1))
      end
    end)
  end

  defp read(state, handed, inputs) do
    fuel = min(state.fuel, @fuel)
    {arguments, fits, inner} = inputs.(%{state | fuel: fuel}, arity(handed))

    {sites, inner} =
      State.sites_apart(inner, fn state ->
        {value, state} = Call.value(state, handed, arguments)
        # It can give back another function, as those of `Stream` do.
        {value, check(state, value, &anything/2)}
      end)

    state = %{inner | fuel: state.fuel - fuel + inner.fuel}

    sites
    |> Enum.filter(&State.broken_contract?(&1.reason))
    |> Enum.reduce(state, &State.raise_inside(&2, &1, fits))
  catch
    {:sequent, :out_of_fuel} when state.fuel > 1 -> nil
  end

  # Whether the condition holds is not known at all.
  defp perhaps(state, function) do
    {broken, state} = State.fresh(state, :Bool)
    State.raise_if(state, broken, {:callee_requires, function})
  end

  # -- Which functions, and what they get --------------------------------------------------------

  # What is known about a value can hold the same value many times, so each is looked at once.
  defp functions(values), do: values |> functions({[], %{}}) |> elem(0) |> Enum.reverse()

  defp functions(values, found), do: Enum.reduce(values, found, &function/2)

  defp function(%Value{term: term} = value, {found, seen} = before) do
    case parts(value.known) do
      _ when is_map_key(seen, term) -> before
      :itself -> {[value | found], Map.put(seen, term, true)}
      [] -> before
      parts -> functions(parts, {found, Map.put(seen, term, true)})
    end
  end

  defp parts({:function, {:given, _, _}}), do: []
  defp parts({:function, _}), do: :itself
  defp parts({:either, _, yes, no}), do: [yes, no]
  defp parts({:tuple, parts}), do: parts
  defp parts({:cons, head, tail}), do: [head, tail]
  defp parts({:map, fields}), do: Map.values(fields)
  defp parts({:changed, earlier, fields}), do: [earlier | Map.values(fields)]
  defp parts(_), do: []

  defp arity(%{known: {:function, {:capture, {_, _, _, arity}}}}), do: arity

  defp arity(%{known: {:function, {:fn, [{:->, _, [head, _]} | _], _, _}}}) do
    case head do
      [{:when, _, parts}] -> length(parts) - 1
      _ -> length(head)
    end
  end

  # An element of the collection, if the function gets one. Otherwise what the `@spec` of a function of the project says.
  defp inputs(state, nil, _, _, wanted), do: anything(state, wanted)

  defp inputs(state, {side, module, name, arity} = function, arguments, at, wanted) do
    case given()[{module, name, arity}] do
      {collection, ^at, gets} when length(gets) == wanted ->
        elements(state, Enum.at(arguments, collection), gets)

      _ ->
        with true <- Program.own?(state.program, module),
             [{types, _, bounds}] <- Program.signatures(state.program, function) do
          declared(state, {Enum.at(types, at), Form.scope(side, module, bounds)}, wanted)
        else
          _ -> anything(state, wanted)
        end
    end
  end

  defp elements(state, collection, gets) do
    {values, {conditions, state}} =
      Enum.map_reduce(gets, {[], state}, fn
        :element, {conditions, state} ->
          {value, fits, state} = Lists.some_element(state, collection)
          {value, {[fits | conditions], state}}

        :any, {conditions, state} ->
          {[value], true, state} = anything(state, 1)
          {value, {conditions, state}}
      end)

    {values, Term.all(conditions), state}
  end

  defp declared(state, type, wanted) do
    case Types.given(Value.new(:N), type) do
      %{known: {:function, {:given, types, _}}} when length(types) == wanted ->
        {values, {conditions, state}} =
          Enum.map_reduce(types, {[], state}, fn type, {conditions, state} ->
            {value, fits, state} = Types.some(state, type)
            {value, {[fits | conditions], state}}
          end)

        {values, Term.all(conditions), state}

      _ ->
        anything(state, wanted)
    end
  end

  defp anything(state, count) do
    {values, state} =
      Enum.map_reduce(1..count//1, state, fn _, state ->
        {symbol, state} = State.fresh(state, :V)
        {Value.new(symbol), state}
      end)

    {values, true, state}
  end

  # -- Does it call something with a condition ---------------------------------------------------

  defp asked_by(state, handed), do: state |> asked_by([handed], %{}, []) |> Enum.uniq()

  defp asked_by(_, [], _, asking), do: asking

  defp asked_by(state, [%{known: {:function, function}, term: term} | rest], seen, found) do
    if is_map_key(seen, term) do
      asked_by(state, rest, seen, found)
    else
      {calls, captured} = calls(state, function)
      more = Enum.flat_map(calls, &asking(state.program, state.side, &1))
      asked_by(state, functions(captured) ++ rest, Map.put(seen, term, true), more ++ found)
    end
  end

  defp calls(_, {:capture, {_, module, name, arity}}), do: {[{module, name, arity}], []}

  # The function in which it is written calls everything that it calls. So most of them need no look.
  defp calls(state, {:fn, clauses, variables, {side, module, name, arity}}) do
    calls =
      if asking(state.program, side, {module, name, arity}) == [],
        do: [],
        else: Calls.in_code(state.program, side, module, clauses)

    {calls, Map.values(variables)}
  end

  # The functions with a `@requires` that a call reaches, also through other functions of the project.
  defp asking(program, side, {module, name, arity}) do
    Program.remember(program, {:asking, side, module, name, arity}, fn ->
      reach(program, [{side, module, name, arity}], %{}, [])
    end)
  end

  defp asking(_, _, _), do: []

  defp reach(_, [], _, found), do: Enum.sort(found)

  defp reach(program, [{side, module, name, arity} = function | rest], seen, found) do
    cond do
      is_map_key(seen, function) or not Program.own?(program, module) ->
        reach(program, rest, seen, found)

      Contract.of(program, function, :requires) != [] ->
        reach(program, rest, Map.put(seen, function, true), [{module, name, arity} | found])

      true ->
        more =
          for {module, name, arity} <- Calls.of(program, function) || [],
              do: {side, module, name, arity}

        reach(program, more ++ rest, Map.put(seen, function, true), found)
    end
  end
end
