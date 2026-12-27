defmodule Sequent.Termination.Measure do
  @moduledoc """
  Builds candidate measures that decrease on recursive calls.

  A measure turns the arguments of a call into an integer. If each call that a function makes to itself has a smaller
  measure than the call it is in, and none goes below zero, then the calls come to an end.

  | Measure | Meaning |
  |---------|---------|
  | `{:size, positions}` | how many elements lists, tuples and maps have, with all that is inside them, added up |
  | `{:weight, positions}` | the same, and each integer above zero counts as many as it says |
  | `{:value, position}` | an integer |
  | `{:below_zero, position}` | an integer with its sign turned around |
  | `{:distance, from, to}` | how far one integer is below another |
  | `{:bytes, position}` | the length of a binary |

  What is said here about sizes holds for every value there is, since values are finite.
  """

  alias Sequent.State
  alias Sequent.Term
  alias Sequent.Types.Form
  alias Sequent.Value

  @type t ::
          {:size | :weight, [non_neg_integer()]}
          | {:value | :below_zero | :bytes, non_neg_integer()}
          | {:distance, non_neg_integer(), non_neg_integer()}

  # More are not tried for one function. Each is a question to the engine.
  @most 8

  @doc """
  The measures that are worth a try, given the declared types of the arguments and which arguments change.

      iex> alias Sequent.Termination.Measure
      iex> program = Sequent.Program.new()
      iex> integer = {:form, {:integer, nil, nil}}
      iex> Measure.candidates(program, [integer, {:form, {:list, integer, false}}], [1])
      [size: [1], weight: [1]]
      iex> Measure.candidates(program, [integer, integer], [0])
      [value: 0, distance: {0, 1}, distance: {1, 0}, below_zero: 0]
  """
  @spec candidates(Sequent.Program.t(), [Form.typed()], [non_neg_integer()]) :: [tuple()]
  def candidates(program, types, changing) do
    kinds = types |> Enum.with_index() |> Enum.map(fn {type, at} -> {at, kind(program, type)} end)
    at = fn kind -> for {position, ^kind} <- kinds, do: position end
    changing = fn kind -> Enum.filter(at.(kind), &(&1 in changing)) end

    sizes = changing.(:size)
    numbers = changing.(:number)

    Enum.take(
      Enum.map(sizes, &{:size, [&1]}) ++
        Enum.map(changing.(:bytes), &{:bytes, &1}) ++
        Enum.map(numbers, &{:value, &1}) ++
        together(sizes) ++
        distances(at.(:number), numbers) ++
        Enum.map(numbers, &{:below_zero, &1}),
      @most
    )
  end

  defp together([]), do: []
  defp together([_] = sizes), do: [{:weight, sizes}]
  defp together(sizes), do: [{:size, sizes}, {:weight, sizes}]

  defp distances(numbers, changing) do
    for from <- numbers,
        to <- numbers,
        from != to and (from in changing or to in changing),
        do: {:distance, {from, to}}
  end

  @doc """
  The same measures, with those first that are seen to get smaller for most of the calls: a number from which something is
  taken away, or one that comes closer to another. A good first guess saves the time for all others.

  The weight is left out when another measure is seen to get smaller for all calls. It takes many more steps to compare.

      iex> alias Sequent.Termination.Measure
      iex> [a, b] = for number <- [{:x, 1}, {:x, 2}], do: Sequent.Value.new({:I, [number]})
      iex> less = Sequent.Value.new({:I, [{:-, [{:x, 2}, 1]}]})
      iex> Measure.likely([value: 0, value: 1, distance: {0, 1}], [a, b], [[a, less]])
      [value: 1, distance: {0, 1}, value: 0]
  """
  @spec likely([tuple()], [Value.t()], [[Value.t()]]) :: [tuple()]
  def likely(measures, arguments, calls) do
    counted =
      for measure <- measures, do: {measure, Enum.count(calls, &falls?(measure, arguments, &1))}

    clear? = Enum.any?(counted, fn {_, falls} -> falls == length(calls) end)

    for {measure, _} <- Enum.sort_by(counted, fn {_, falls} -> -falls end),
        not (clear? and elem(measure, 0) == :weight),
        do: measure
  end

  defp falls?({:value, at}, arguments, call), do: step(arguments, call, at) == :down
  defp falls?({:below_zero, at}, arguments, call), do: step(arguments, call, at) == :up

  defp falls?({:distance, {from, to}}, arguments, call) do
    {step(arguments, call, from), step(arguments, call, to)} in [
      {:up, :none},
      {:none, :down},
      {:up, :down}
    ]
  end

  defp falls?({:size, positions}, arguments, call) do
    Enum.any?(positions, fn at ->
      inside?(Enum.at(call, at).term, Enum.at(arguments, at).term)
    end)
  end

  defp falls?(_, _, _), do: false

  defp step(arguments, call, at) do
    before = integer(arguments, at)

    case integer(call, at) do
      ^before -> :none
      {:-, [^before, step]} when is_integer(step) and step > 0 -> :down
      {:+, [^before, step]} when is_integer(step) and step > 0 -> :up
      {:+, [step, ^before]} when is_integer(step) and step > 0 -> :up
      _ -> :unclear
    end
  end

  # A part of a value, such as the tail of a list.
  defp inside?({field, [term]}, whole) when field in [:hd, :tl, :th, :tt, :ts],
    do: term == whole or inside?(term, whole)

  defp inside?(_, _), do: false

  defp kind(program, type) do
    case Form.of(program, type) do
      {:union, types} -> types |> Enum.map(&kind(program, &1)) |> one_kind()
      {:partly, _, wider, _} -> kind(program, wider)
      form -> kind(form)
    end
  end

  defp kind({:integer, _, _}), do: :number
  defp kind({:literal, literal}) when is_integer(literal), do: :number
  defp kind({:literal, literal}) when is_atom(literal), do: :nothing
  defp kind({:bits, _, _}), do: :bytes
  defp kind({:function, _, _}), do: :nothing
  defp kind(form) when form in [:atom, :float, :pid, :reference, :port, :none], do: :nothing
  defp kind(_), do: :size

  defp one_kind(kinds) do
    case Enum.uniq(kinds) -- [:nothing] do
      [] -> :nothing
      [kind] -> kind
      _ -> :size
    end
  end

  @doc "The measure of some arguments, with what has to be known to compare it."
  @spec of(State.t(), tuple(), [Value.t()]) :: {Term.t(), State.t()}
  def of(state, {kind, positions}, arguments) when kind in [:size, :weight] do
    {sizes, state} =
      Enum.map_reduce(positions, state, fn position, state ->
        term = Enum.at(arguments, position).term
        state |> unfold(kind, term) |> size(kind, term)
      end)

    {sum(sizes), state}
  end

  def of(state, {:value, position}, arguments), do: {integer(arguments, position), state}

  def of(state, {:below_zero, position}, arguments),
    do: {{:-, [integer(arguments, position)]}, state}

  def of(state, {:distance, {from, to}}, arguments),
    do: {{:-, [integer(arguments, to), integer(arguments, from)]}, state}

  def of(state, {:bytes, position}, arguments) do
    length = {:blen, [Term.field(:b, Enum.at(arguments, position).term)]}
    {length, State.fact(state, {:>=, [length, 0]})}
  end

  defp integer(arguments, position), do: Term.field(:i, Enum.at(arguments, position).term)
  defp sum([term]), do: term
  defp sum(terms), do: {:+, terms}

  # -- Sizes -------------------------------------------------------------------------------------

  # Lists count one for each element and what is inside it, tuples too, and a map is larger than each of its values.
  # Everything else has size 0. The elements of a tuple from some position on are a tuple again, so one function is enough.
  defp size(state, kind, term) do
    {size, state} = State.apply_unknown(state, kind, :Int, [term])
    state = State.fact(state, {:>=, [size, 0]})
    {size, if(kind == :weight, do: number(state, term, size), else: state)}
  end

  defp number(state, term, size) do
    value = Term.field(:i, term)
    counts = Term.if_then({:>=, [value, 0]}, value, 0)
    State.fact(state, Term.any([Term.negate(Term.is(:I, term)), Term.equal(size, counts)]))
  end

  # Says how large a value is for each place at which the term takes one apart or puts one together.
  defp unfold(state, kind, term) do
    definitions = for {:define, symbol, _, term} <- state.items, into: %{}, do: {symbol, term}
    {_, places} = places(term, definitions, {MapSet.new(), []})
    Enum.reduce(places, state, &place(&2, kind, &1, definitions))
  end

  defp places(term, definitions, {seen, found}) do
    if term in seen do
      {seen, found}
    else
      found = {MapSet.put(seen, term), [term | found]}

      case term do
        {kind, number} when kind in [:x, :f] and is_integer(number) ->
          if is_map_key(definitions, term),
            do: places(definitions[term], definitions, found),
            else: found

        {_, arguments} when is_list(arguments) ->
          Enum.reduce(arguments, found, &places(&1, definitions, &2))

        _ ->
          found
      end
    end
  end

  defp place(state, kind, {field, [list]}, _) when field in [:hd, :tl],
    do: list_size(state, kind, list)

  defp place(state, kind, {:C, _} = list, _), do: list_size(state, kind, list)

  defp place(state, kind, {field, [rest]}, _) when field in [:th, :tt],
    do: tuple_size(state, kind, rest)

  defp place(state, kind, {:TC, _} = rest, _), do: tuple_size(state, kind, rest)

  defp place(state, kind, {:val, [entry]} = value, definitions) do
    case Map.get(definitions, entry, entry) do
      {:select, [{:cont, [{:m, [map]}]}, _]} ->
        {inner, state} = size(state, kind, value)
        {outer, state} = size(state, kind, map)
        there = Term.all([Term.is(:M, map), Term.is(:some, entry)])
        State.fact(state, Term.any([Term.negate(there), {:<, [inner, outer]}]))

      _ ->
        state
    end
  end

  defp place(state, _, _, _), do: state

  defp list_size(state, kind, list) do
    parts = [Term.field(:hd, list), Term.field(:tl, list)]
    empty = Term.is(:N, list)
    {size, state} = size(state, kind, list)
    state = State.fact(state, Term.any([Term.negate(empty), Term.equal(size, 0)]))
    one_more(state, kind, Term.is(:C, list), size, parts)
  end

  defp tuple_size(state, kind, elements) do
    parts = [Term.field(:th, elements), {:T, [Term.field(:tt, elements)]}]
    {size, state} = size(state, kind, {:T, [elements]})
    one_more(state, kind, Term.is(:TC, elements), size, parts)
  end

  defp one_more(state, kind, condition, whole, parts) do
    {sizes, state} = Enum.map_reduce(parts, state, &size(&2, kind, &1))
    State.fact(state, Term.any([Term.negate(condition), Term.equal(whole, {:+, [1 | sizes]})]))
  end
end
