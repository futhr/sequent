defmodule Sequent.Eval.Collections do
  @moduledoc """
  Evaluates short collections whose shape is known but whose entries may be symbolic.

  Reading each callback keeps relationships between entries. For example,
  mapping two values to the same key makes the second value visible in
  the resulting map. With `Enum.map_reduce/3`, each entry sees the
  accumulator returned by the preceding call.

  We follow up to four entries in a list and both traversal orders of a
  two-entry plain map. Sorting is limited to two entries. Larger inputs
  go back to the ordinary call evaluator.
  """

  alias Sequent.Eval
  alias Sequent.Eval.Call
  alias Sequent.Eval.Pattern
  alias Sequent.Primitives.Maps
  alias Sequent.State
  alias Sequent.Term
  alias Sequent.Value

  @transforms [
    {Enum, :map},
    {Enum, :all?},
    {Enum, :sum_by},
    {Enum, :sort_by},
    {Map, :new},
    {MapSet, :new}
  ]
  @operations Enum.map(@transforms, fn {mod, name} -> {mod, name, 2} end) ++
                [
                  {Enum, :take, 2},
                  {MapSet, :member?, 2},
                  {Enum, :sort, 1},
                  {Enum, :map_reduce, 3},
                  {Map, :new, 1}
                ]
  @max_items 4

  @doc "Reads an operation when all of its entries are available."
  @spec call(State.t(), Sequent.Program.function_id(), [Value.t()]) :: Eval.result() | :no
  def call(%{settings: %{equations: false}}, _, _), do: :no

  def call(state, {_, mod, name, arity} = id, [%Value{known: {:either, test, left, right}} | args])
      when {mod, name, arity} in @operations do
    result =
      State.branch(
        State.step(state),
        test,
        &Call.named(&1, id, [left | args]),
        &Call.named(&1, id, [right | args])
      )

    if name == :map_reduce, do: join_pair(result), else: result
  end

  def call(state, {_, Enum, :map_reduce, 3}, [collection, initial, fun]) do
    if callback?(fun, 2) and Eval.pure_function?(state, fun),
      do: join_pair(walk(state, {Enum, :map_reduce}, collection, {initial, fun})),
      else: :no
  end

  def call(state, {_, Enum, :sort, 1}, [list]) do
    case items(list, 2) do
      entries when is_list(entries) ->
        finish(State.step(state), {Enum, :sort_by}, entries, entries)

      _ ->
        :no
    end
  end

  def call(state, {_, Enum, :take, 2}, [list, count]) do
    case items(list, @max_items) do
      items when is_list(items) -> take(state, items, count)
      _ -> :no
    end
  end

  def call(state, {_, mod, name, 2}, [collection, fun]) when {mod, name} in @transforms do
    if callback?(fun, 1) and Eval.pure_function?(state, fun),
      do: walk(state, {mod, name}, collection, fun),
      else: :no
  end

  def call(_, _, _), do: :no

  defp callback?(%Value{known: {:function, {:capture, {_, _, _, arity}}}}, arity), do: true

  defp callback?(%Value{known: {:function, {:fn, clauses, _, _}}}, arity) do
    match?([{_, args, _, _} | _] when length(args) == arity, Eval.arrows(clauses))
  end

  defp callback?(_, _), do: false

  defp walk(state, op, %Value{known: {:map, fields}} = map, fun)
       when map_size(fields) <= 2 and not is_map_key(fields, :__struct__) do
    case Maps.pairs(state, map) do
      nil ->
        :no

      {pairs, state} ->
        {items, state} = Enum.map_reduce(pairs, state, fn {k, v}, s -> State.tuple(s, [k, v]) end)
        orders(state, op, items, fun)
    end
  end

  defp walk(state, op, list, fun) do
    case items(list, @max_items) do
      items when is_list(items) -> run(state, op, items, fun)
      _ -> :no
    end
  end

  defp items(%Value{known: {:literal, []}}, _), do: []

  defp items(%Value{known: {:cons, head, tail}}, left) when left > 0 do
    with rest when is_list(rest) <- items(tail, left - 1), do: [head | rest]
  end

  defp items(_, _), do: nil

  defp orders(state, op, [left, right], fun) do
    {order, state} = State.fresh(state, :Bool)

    State.branch(state, order, &run(&1, op, [left, right], fun), &run(&1, op, [right, left], fun))
  end

  defp orders(state, op, items, fun), do: run(state, op, items, fun)

  defp run(state, {Enum, :all?}, items, fun), do: every(state, items, fun)

  defp run(state, {Enum, :map_reduce}, items, {initial, fun}) do
    map_reduce(state, items, fun, initial, [])
  end

  defp run(state, {Enum, :sum_by}, items, fun) do
    Enum.reduce_while(items, State.literal(state, 0), fn item, {total, state} ->
      {value, state} = Call.value(state, fun, [item])
      next = Call.named(state, {state.side, :erlang, :+, 2}, [total, value])
      if elem(next, 1).raised == true, do: {:halt, next}, else: {:cont, next}
    end)
  end

  defp run(_, {Enum, :sort_by}, [_, _, _ | _], _), do: :no

  defp run(state, op, items, fun) do
    {values, state} =
      Enum.map_reduce(items, state, fn item, s ->
        if s.raised == true, do: {State.nothing(), s}, else: Call.value(s, fun, [item])
      end)

    finish(state, op, items, values)
  end

  defp map_reduce(%State{raised: true} = state, _, _, _, _), do: {State.nothing(), state}

  defp map_reduce(state, [], _, acc, reversed) do
    {list, state} = State.list(state, Enum.reverse(reversed))
    State.tuple(state, [list, acc])
  end

  defp map_reduce(state, [item | rest], fun, acc, reversed) do
    {pair, state} = join_pair(Call.value(State.step(state), fun, [item, acc]))
    {fits, {entry, next}} = Pattern.pair(pair)
    {entry, state} = join_pair({entry, state})
    state = State.raise_if(state, Term.negate(fits), {:raises, {Enum, :map_reduce, 3}})
    map_reduce(state, rest, fun, next, [entry | reversed])
  end

  # Keep the list and the accumulator under the same choice. Otherwise
  # destructuring the result discards the known shape of both lists.
  defp join_pair({%Value{known: {:either, test, left, right}}, state} = result) do
    with {:tuple, [a, b]} <- left.known, {:tuple, [x, y]} <- right.known do
      {head, state} = State.choose(state, test, a, x)
      {tail, state} = State.choose(state, test, b, y)
      State.tuple(state, [head, tail])
    else
      _ -> result
    end
  end

  defp join_pair(result), do: result

  defp every(state, [], _), do: State.literal(state, true)

  defp every(state, [item | more], fun) do
    {test, state} = Call.value(state, fun, [item])
    State.branch(state, Value.truthy(test), &every(&1, more, fun), &State.literal(&1, false))
  end

  defp finish(%State{raised: true} = state, _, _, _), do: {State.nothing(), state}
  defp finish(state, {Enum, :map}, _, values), do: State.list(state, values)

  defp finish(state, {Enum, :sort_by}, [a, b], [x, y]) do
    {ordered, state} = in_order(state, x, y)
    State.branch(state, ordered, &State.list(&1, [a, b]), &State.list(&1, [b, a]))
  end

  defp finish(state, {Enum, :sort_by}, items, _), do: State.list(state, items)

  defp finish(state, {mod, :new}, _, values) do
    {list, state} = State.list(state, values)
    constructor = if mod == Map, do: {:maps, :from_list, 1}, else: {MapSet, :new, 1}
    {module, name, arity} = constructor
    Call.named(state, {state.side, module, name, arity}, [list])
  end

  defp in_order(state, %Value{known: {:tuple, xs}}, %Value{known: {:tuple, ys}})
       when length(xs) == length(ys) and length(xs) in [2, 3] do
    compare_fields(state, xs, ys)
  end

  defp in_order(state, x, y), do: ordered(state, x, y)

  defp compare_fields(state, [x], [y]), do: ordered(state, x, y)

  defp compare_fields(state, [x | xs], [y | ys]) do
    {tie, state} = compare_fields(state, xs, ys)
    {before, state} = ordered(state, x, y)
    {reverse, state} = ordered(state, y, x)
    {Term.all([before, Term.any([Term.negate(reverse), tie])]), state}
  end

  defp ordered(state, x, y) do
    {ok, state} = Call.named(state, {state.side, :erlang, :"=<", 2}, [x, y])
    ints = Term.all([Value.is(:I, x), Value.is(:I, y)])
    le = {:<=, [Term.field(:i, x.term), Term.field(:i, y.term)]}
    {Term.if_then(ints, le, Value.truthy(ok)), state}
  end

  defp take(state, items, count) do
    size = length(items)

    state =
      State.raise_if(state, Term.negate(Value.is(:I, count)), {:bad_argument, {Enum, :take, 2}})

    n = Term.field(:i, count.term)

    Enum.reduce((1 - size)..(size - 1)//1, State.list(state, items), fn k, {other, s} ->
      {picked, s} = State.list(s, Enum.take(items, k))
      State.choose(s, Term.equal(n, k), picked, other)
    end)
  end
end
