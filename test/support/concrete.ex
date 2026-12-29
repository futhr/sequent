defmodule Sequent.Test.Concrete do
  @moduledoc """
  Plays the part of the engine when all inputs are known.

  Goes through the definitions of a state in order and computes each one. The answers of the outside world come from
  `Sequent.Test.World`. Anything that rests on an unknown function is `:open`.
  """

  alias Sequent.Library
  alias Sequent.Runner
  alias Sequent.State
  alias Sequent.Test.World
  alias Sequent.Types.Form
  alias Sequent.Types.Member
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

  @doc """
  A value of which only the outermost shape is known: a tuple of so many elements, a list of so many, or a map with these keys. The
  parts are hidden. A model can treat such a value in another way than one that is hidden as a whole.
  """
  @spec shaped(State.t(), term()) :: {Value.t(), State.t()}
  def shaped(state, [_ | _] = list) do
    {elements, tail} = split(list, [])
    {elements, state} = Enum.map_reduce(elements, state, &hidden(&2, &1))
    {tail, state} = if tail == [], do: State.literal(state, []), else: hidden(state, tail)
    State.list(state, elements, tail)
  end

  def shaped(state, tuple) when is_tuple(tuple) do
    {elements, state} = tuple |> Tuple.to_list() |> Enum.map_reduce(state, &hidden(&2, &1))
    State.tuple(state, elements)
  end

  def shaped(state, map) when is_map(map) do
    {pairs, state} =
      Enum.map_reduce(Map.to_list(map), state, fn {key, value}, state ->
        {key, state} = State.literal(state, key)
        {value, state} = hidden(state, value)
        {{key, value}, state}
      end)

    State.map(state, pairs)
  end

  def shaped(state, other), do: State.literal(state, other)

  defp split([head | tail], elements), do: split(tail, [head | elements])
  defp split(tail, elements), do: {Enum.reverse(elements), tail}

  @doc "What the function gives and what it asked the world, or `:open` if something is not known."
  @spec run(State.t(), Value.t()) :: {:known, {:ok, term()} | :raise, [term()]} | {:open, term()}
  def run(state, result) do
    context = context(state, %{}, %{})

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

  @doc """
  What the state says that is not so, when the function has in fact done `real`. An empty list means that the two agree.

  This also looks at what is only known about a result: with the real one in its place, no fact may be false. Where a problem says
  "some function" or "has this type", the real function is run, and the real value is looked at. What is still unknown then says
  nothing.
  """
  @spec wrong(State.t(), Value.t(), {:ok, term()} | :raise) :: [term()]
  def wrong(state, result, real) do
    context = context(state, %{})

    context =
      with {:ok, value} <- real,
           given when given != %{} <- open_parts(result.term, value, context),
           do: context(state, given),
           else: (_ -> context)

    raised = compute(state.raised, context)

    facts =
      for {:fact, _, term} <- state.items, compute(term, context) == false, do: {:fact, term}

    case real do
      :raise ->
        if(raised == false, do: [:returns], else: []) ++ facts

      {:ok, value} ->
        found = compute(result.term, context)
        other? = found != :open and not open?(found) and found !== value

        if(raised == true, do: [:raises], else: []) ++
          if(other?, do: [{:value, found}], else: []) ++ facts
    end
  end

  # Which unknown parts of a term stand for which parts of the real value.
  defp open_parts({:x, _} = symbol, value, context),
    do: if(open?(compute(symbol, context)), do: %{symbol => value}, else: %{})

  defp open_parts({:ite, [condition, yes, no]}, value, context) do
    case compute(condition, context) do
      true -> open_parts(yes, value, context)
      false -> open_parts(no, value, context)
      :open -> %{}
    end
  end

  defp open_parts({:I, [term]}, value, context) when is_integer(value),
    do: open_parts(term, value, context)

  defp open_parts({:M, [term]}, value, context) when is_map(value),
    do: open_parts(term, value, context)

  defp open_parts({:mk, [term]}, value, context) when is_map(value),
    do: open_parts(term, value, context)

  defp open_parts({:T, [term]}, value, context) when is_tuple(value),
    do: open_parts(term, Tuple.to_list(value), context)

  defp open_parts({kind, [head, tail]}, [first | rest], context) when kind in [:C, :TC],
    do: Map.merge(open_parts(head, first, context), open_parts(tail, rest, context))

  defp open_parts(_, _, _), do: %{}

  # `given` has values for what the state leaves open. What it says itself comes first.
  defp context(state, given) do
    unknown = Map.new(state.functions, fn {{key, _, _}, symbol} -> {symbol, key} end)
    context(state, given, unknown)
  end

  defp context(state, given, unknown) do
    context = %{
      program: state.program,
      unknown: unknown,
      values: given,
      world: world_symbols(state),
      literals:
        Map.new(state.literals, fn {{kind, bytes}, number} ->
          {number, {kind, :erlang.binary_to_term(bytes)}}
        end),
      atoms: Map.new(state.atoms, fn {atom, number} -> {number, atom} end)
    }

    state.items
    |> Enum.reverse()
    |> Enum.reduce(context, fn
      {:define, symbol, _, term}, context ->
        value = compute(term, context)

        if open?(value) and is_map_key(given, symbol),
          do: context,
          else: put_in(context.values[symbol], value)

      _, context ->
        context
    end)
  end

  defp world_symbols(state) do
    for {{key, _, 1}, symbol} <- state.functions,
        key in [:world_answers, :world_raises],
        into: %{},
        do: {symbol, key}
  end

  # The test's own world is asked one thing at a time. The library can also ask without an argument, or with several.
  defp questions(history) do
    history
    |> Enum.map(fn
      {_, question} -> question
      call -> call
    end)
    |> Enum.reverse()
  end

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
      is_map_key(context.unknown, operator) -> real(context.unknown[operator], values, context)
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

  # What an unknown function of a problem stands for.
  defp real({kind, {:function, module, name, _}}, values, _) when kind in [:value, :raises],
    do: call(kind, module, name, values)

  # Two integers are added elsewhere, and then this is not used.
  defp real({kind, {:float, operator}}, values, _) when kind in [:value, :raises],
    do: if(Enum.any?(values, &is_float/1), do: call(kind, :erlang, operator, values), else: :open)

  defp real({kind, {module, name}}, values, _) when kind in [:value, :raises],
    do: call(kind, module, name, values)

  defp real({:float, :abs}, [value], _) when is_float(value), do: abs(value)

  defp real(:has_arity, [function, arity], _) when is_integer(arity) and arity >= 0,
    do: is_function(function, arity)

  defp real(:improper, [value], _), do: not proper?(value)

  defp real({:type, key}, [value], context) do
    case Member.of?(context.program, value, typed(key)) do
      :unknown -> :open
      answer -> answer
    end
  end

  defp real(_, _, _), do: :open

  defp proper?([_ | rest]), do: proper?(rest)
  defp proper?(value), do: value == []

  # A private function of the library cannot be called from here.
  defp call(kind, module, name, values) do
    function = {module, name, length(values)}

    if Library.purity(function) == :pure and function_exported?(module, name, length(values)) do
      case {kind, Runner.run(fn -> quietly(module, name, values) end, reductions: 200_000)} do
        {_, :limit} -> :open
        {:raises, outcome} -> elem(outcome, 0) == :raised
        {:value, {:returned, value}} -> value
        {:value, _} -> :open
      end
    else
      :open
    end
  end

  defp quietly(module, name, values) do
    {result, _} = Code.with_diagnostics(fn -> apply(module, name, values) end)
    result
  end

  # The type that a key was made from, see `Sequent.Types.Form.key/2`.
  defp typed({:form, _} = form), do: form
  defp typed({:list, element, nonempty?}), do: {:form, {:list, typed(element), nonempty?}}
  defp typed({:cell, head, tail}), do: {:form, {:cell, typed(head), typed(tail)}}

  defp typed({kind, types}) when kind in [:tuple, :union],
    do: {:form, {kind, Enum.map(types, &typed/1)}}

  defp typed({:function, types, result}),
    do: {:form, {:function, Enum.map(types, &typed/1), result && typed(result)}}

  defp typed(name) when name in [:iolist, :iodata],
    do: {{:type, 0, name, []}, Form.scope(:new, nil)}

  defp typed({type, {side, module, bound}}),
    do:
      {type,
       Form.scope(
         side,
         module,
         Map.new(bound, fn {name, typed} -> {name, {:instance, typed(typed)}} end)
       )}

  defp typed(type), do: {type, Form.scope(:new, nil)}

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
