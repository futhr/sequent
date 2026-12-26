defmodule Sequent.Termination.Measure do
  @moduledoc """
  Numbers that get smaller while a function calls itself.

  A measure turns the arguments of a call into an integer. If each call that a function makes to itself has a smaller
  measure than the call it is in, and none goes below zero, then the calls come to an end.

  | Measure | Meaning |
  |---------|---------|
  | `{:size, positions}` | how many elements lists, tuples and maps have, with all that is inside them, added up |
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
          {:size, [non_neg_integer()]}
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
      [size: [1]]
      iex> Measure.candidates(program, [integer, integer], [0])
      [value: 0, distance: {0, 1}, distance: {1, 0}, below_zero: 0]
  """
  @spec candidates(Sequent.Program.t(), [Form.typed()], [non_neg_integer()]) :: [tuple()]
  def candidates(program, types, changing) do
    kinds = types |> Enum.with_index() |> Enum.map(fn {type, at} -> {at, kind(program, type)} end)
    at = fn kind -> for {position, ^kind} <- kinds, do: position end
    changes? = &(&1 in changing)
    numbers = at.(:number)
    sizes = Enum.filter(at.(:size), changes?)

    single = Enum.map(sizes, &{:size, [&1]})
    together = if length(sizes) > 1, do: [{:size, sizes}], else: []
    bytes = for position <- at.(:bytes), changes?.(position), do: {:bytes, position}
    values = for position <- numbers, changes?.(position), do: {:value, position}
    negative = for position <- numbers, changes?.(position), do: {:below_zero, position}

    distances =
      for from <- numbers,
          to <- numbers,
          from != to and (changes?.(from) or changes?.(to)),
          do: {:distance, {from, to}}

    Enum.take(single ++ bytes ++ values ++ together ++ distances ++ negative, @most)
  end

  defp kind(program, type) do
    case Form.of(program, type) do
      {:union, types} -> types |> Enum.map(&kind(program, &1)) |> together()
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

  defp together(kinds) do
    case Enum.uniq(kinds) -- [:nothing] do
      [] -> :nothing
      [kind] -> kind
      _ -> :size
    end
  end

  @doc "The measure of some arguments, with what has to be known to compare it."
  @spec of(State.t(), tuple(), [Value.t()]) :: {Term.t(), State.t()}
  def of(state, {:size, positions}, arguments) do
    {sizes, state} =
      Enum.map_reduce(positions, state, fn position, state ->
        term = Enum.at(arguments, position).term
        size(unfold(state, term), term)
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
  defp size(state, term) do
    {size, state} = State.apply_unknown(state, :size, :Int, [term])
    {size, State.fact(state, {:>=, [size, 0]})}
  end

  # Says how large a value is for each place at which the term takes one apart or puts one together.
  defp unfold(state, term) do
    definitions = for {:define, symbol, _, term} <- state.items, into: %{}, do: {symbol, term}
    {_, places} = places(term, definitions, {MapSet.new(), []})
    Enum.reduce(places, state, &place(&2, &1, definitions))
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

  defp place(state, {field, [list]}, _) when field in [:hd, :tl], do: list_size(state, list)
  defp place(state, {:C, _} = list, _), do: list_size(state, list)
  defp place(state, {field, [rest]}, _) when field in [:th, :tt], do: tuple_size(state, rest)
  defp place(state, {:TC, _} = rest, _), do: tuple_size(state, rest)

  defp place(state, {:val, [entry]} = value, definitions) do
    case Map.get(definitions, entry, entry) do
      {:select, [{:cont, [{:m, [map]}]}, _]} ->
        {inner, state} = size(state, value)
        {outer, state} = size(state, map)
        there = Term.all([Term.is(:M, map), Term.is(:some, entry)])
        State.fact(state, Term.any([Term.negate(there), {:<, [inner, outer]}]))

      _ ->
        state
    end
  end

  defp place(state, _, _), do: state

  defp list_size(state, list) do
    parts = [Term.field(:hd, list), Term.field(:tl, list)]
    empty = Term.is(:N, list)
    {size, state} = size(state, list)
    state = State.fact(state, Term.any([Term.negate(empty), Term.equal(size, 0)]))
    one_more(state, Term.is(:C, list), size, parts)
  end

  defp tuple_size(state, elements) do
    parts = [Term.field(:th, elements), {:T, [Term.field(:tt, elements)]}]
    {size, state} = size(state, {:T, [elements]})
    one_more(state, Term.is(:TC, elements), size, parts)
  end

  defp one_more(state, condition, whole, parts) do
    {sizes, state} = Enum.map_reduce(parts, state, &size(&2, &1))
    State.fact(state, Term.any([Term.negate(condition), Term.equal(whole, {:+, [1 | sizes]})]))
  end
end
