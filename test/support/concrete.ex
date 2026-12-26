defmodule Sequent.Test.Concrete do
  @moduledoc """
  Plays the part of the engine when all inputs are known.

  Goes through the definitions of a state in order and computes each one. The answers of the outside world come from
  `Sequent.Test.World`. Anything that rests on an unknown function is `:open`.
  """

  alias Sequent.State
  alias Sequent.Test.World
  alias Sequent.Value

  @doc """
  A value that the evaluator knows nothing about, although `run/2` does.

  With a known argument the evaluator runs the real function. Only with a hidden one does it use its own model.
  """
  @spec hidden(State.t(), term()) :: {Value.t(), State.t()}
  def hidden(state, term) do
    {value, state} = State.literal(state, term)
    symbol = {:x, state.next}
    item = {:define, symbol, :V, value.term}
    {Value.new(symbol), %{state | next: state.next + 1, items: [item | state.items]}}
  end

  @doc "What the function gives and what it asked the world, or `:open` if something is not known."
  @spec run(State.t(), Value.t()) :: {:known, {:ok, term()} | :raise, [term()]} | {:open, term()}
  def run(state, result) do
    context = %{
      values: %{},
      world: world_symbols(state),
      literals:
        Map.new(state.literals, fn {{kind, bytes}, number} ->
          {number, {kind, :erlang.binary_to_term(bytes)}}
        end),
      atoms: Map.new(state.atoms, fn {atom, number} -> {number, atom} end)
    }

    context =
      state.items
      |> Enum.reverse()
      |> Enum.reduce(context, fn
        {:define, symbol, _, term}, context ->
          put_in(context.values[symbol], compute(term, context))

        _, context ->
          context
      end)

    case {compute(state.raised, context), compute(state.history, context)} do
      {:open, _} ->
        {:open, :raised}

      {_, :open} ->
        {:open, :history}

      {true, history} ->
        {:known, :raise, questions(history)}

      {false, history} ->
        case compute(result.term, context) do
          :open ->
            {:open, :value}

          value ->
            if open?(value), do: {:open, :value}, else: {:known, {:ok, value}, questions(history)}
        end
    end
  end

  defp world_symbols(state) do
    for {{key, _, 1}, symbol} <- state.functions,
        key in [:world_answers, :world_raises],
        into: %{},
        do: {symbol, key}
  end

  defp questions(history),
    do: history |> Enum.map(fn {_, question} -> question end) |> Enum.reverse()

  defp open?(:open), do: true
  defp open?([head | tail]), do: open?(head) or open?(tail)
  defp open?(value) when is_tuple(value), do: value |> Tuple.to_list() |> open?()
  defp open?(value) when is_map(value), do: value |> Map.to_list() |> open?()
  defp open?(_), do: false

  # Values of the sort V become Elixir terms. The other sorts become numbers, booleans, lists and maps.
  defp compute(term, _) when is_integer(term) or is_boolean(term), do: term
  defp compute(:N, _), do: []
  defp compute(:TN, _), do: []
  defp compute(:none, _), do: :none
  defp compute(:nomap, _), do: %{}
  defp compute({:x, _} = symbol, context), do: Map.get(context.values, symbol, :open)

  defp compute({:ite, [condition, yes, no]}, context) do
    case compute(condition, context) do
      true -> compute(yes, context)
      false -> compute(no, context)
      :open -> :open
    end
  end

  defp compute({:and, terms}, context), do: decide(terms, context, false)
  defp compute({:or, terms}, context), do: decide(terms, context, true)

  defp compute({:I, [number]}, context), do: compute(number, context)

  defp compute({:A, [number]}, context),
    do: with(n when is_integer(n) <- compute(number, context), do: Map.fetch!(context.atoms, n))

  defp compute({kind, [number]}, context) when kind in [:B, :O],
    do: literal(compute(number, context), context)

  defp compute({:C, [head, tail]}, context), do: [compute(head, context) | compute(tail, context)]

  defp compute({:TC, [head, tail]}, context),
    do: [compute(head, context) | compute(tail, context)]

  defp compute({:T, [elements]}, context),
    do: with(list when is_list(list) <- compute(elements, context), do: List.to_tuple(list))

  defp compute({:M, [content]}, context), do: compute(content, context)
  defp compute({:mk, [array]}, context), do: compute(array, context)
  defp compute({:some, [value]}, context), do: {:some, compute(value, context)}

  defp compute({operator, terms} = term, context) do
    values = Enum.map(terms, &compute(&1, context))

    cond do
      is_map_key(context.world, operator) -> world(context.world[operator], hd(values), context)
      operator == :store -> store(values)
      Enum.any?(values, &open?/1) -> :open
      true -> known(operator, values, term, context)
    end
  end

  defp decide(terms, context, stop) do
    values = Enum.map(terms, &compute(&1, context))

    cond do
      stop in values -> stop
      :open in values -> :open
      true -> not stop
    end
  end

  defp literal(number, context) when is_integer(number) do
    case context.literals do
      %{^number => {_, literal}} -> literal
      _ -> :open
    end
  end

  defp literal(value, _), do: value

  defp store([:open | _]), do: :open
  defp store([_, :open, _]), do: :open
  defp store([map, key, :none]), do: Map.delete(map, key)
  defp store([map, key, {:some, value}]), do: Map.put(map, key, value)
  defp store(_), do: :open

  # Only questions to the test's own world have an answer.
  defp world(kind, [{label, question} | _], context) when is_integer(label) do
    case context.literals[label] do
      {:label, {:call, {:function, World, :ask, 1}}} ->
        case {kind, World.answer(question)} do
          {:world_answers, {:ok, value}} -> value
          {:world_answers, :raise} -> nil
          {:world_raises, answer} -> answer == :raise
        end

      _ ->
        :open
    end
  end

  defp world(_, _, _), do: :open

  defp known(:=, [a, b], _, _), do: a === b
  defp known(:loose, [a, b], _, _), do: a == b
  defp known(:not, [a], _, _), do: not a
  defp known(:"=>", [a, b], _, _), do: not a or b
  defp known(:<, [a, b], _, _), do: a < b
  defp known(:>, [a, b], _, _), do: a > b
  defp known(:<=, [a, b], _, _), do: a <= b
  defp known(:>=, [a, b], _, _), do: a >= b
  defp known(:+, values, _, _), do: Enum.sum(values)
  defp known(:*, [a, b], _, _), do: a * b
  defp known(:-, [a], _, _) when is_integer(a), do: -a
  defp known(:-, [a, b], _, _), do: a - b
  defp known(:abs, [a], _, _), do: abs(a)
  defp known(:quot, [_, 0], _, _), do: 0
  defp known(:quot, [a, b], _, _), do: div(a, b)
  defp known(:truthy, [a], _, _), do: a not in [nil, false]
  defp known(:cont, [map], _, _) when is_map(map), do: map

  defp known(:select, [map, key], _, _) when is_map(map) do
    if is_map_key(map, key), do: {:some, Map.fetch!(map, key)}, else: :none
  end

  defp known(:blen, [text], _, _) when is_binary(text), do: byte_size(text)

  defp known(:less, [a, b], _, _) when is_integer(a) and is_integer(b), do: a < b
  defp known(:kind, [value], _, _) when is_float(value), do: 0
  defp known({:is, :some}, [value], _, _), do: match?({:some, _}, value)
  defp known({:is, :TC}, [value], _, _), do: value != []
  defp known({:is, :I}, [value], _, _), do: is_integer(value)
  defp known({:is, :A}, [value], _, _), do: is_atom(value)
  defp known({:is, :B}, [value], _, _), do: is_binary(value)
  defp known({:is, :C}, [value], _, _), do: is_list(value) and value != []
  defp known({:is, :T}, [value], _, _), do: is_tuple(value)
  defp known({:is, :M}, [value], _, _), do: is_map(value)
  defp known({:is, :O}, [value], _, _), do: is_float(value)
  defp known(:hd, [[head | _]], _, _), do: head
  defp known(:tl, [[_ | tail]], _, _), do: tail
  defp known(:th, [[head | _]], _, _), do: head
  defp known(:tt, [[_ | tail]], _, _), do: tail
  defp known(:ts, [tuple], _, _) when is_tuple(tuple), do: Tuple.to_list(tuple)
  defp known(:val, [{:some, value}], _, _), do: value
  # A part of a value of another kind can be anything, as it can for the engine.
  defp known(:i, [value], _, _) when is_integer(value), do: value
  defp known(:b, [value], _, _) when is_binary(value), do: value
  defp known(:m, [value], _, _) when is_map(value), do: value
  defp known(:o, [value], _, _) when is_float(value), do: value
  defp known(:a, [value], _, _) when is_atom(value), do: value
  defp known(_, _, _, _), do: :open
end
