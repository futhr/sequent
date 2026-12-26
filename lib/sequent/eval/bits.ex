defmodule Sequent.Eval.Bits do
  @moduledoc """
  Builds and matches binaries.

  Known here: literal text, texts joined from other texts, and lengths. The single bytes of a binary are not. So a
  pattern on bytes may match or not, but it does the same for the same input, and what it names has the
  kind and the range of its segment.
  """

  alias Sequent.Eval
  alias Sequent.Eval.Pattern
  alias Sequent.Identity
  alias Sequent.Reader
  alias Sequent.State
  alias Sequent.Term
  alias Sequent.Types
  alias Sequent.Value

  @binary [:binary, :bytes]
  @bits [:bitstring, :bits]
  @utf [:utf8, :utf16, :utf32]

  @typep segment :: %{
           value: Macro.t(),
           kind: atom(),
           size: Macro.t() | nil,
           unit: pos_integer() | nil,
           flags: [atom()]
         }

  # -- Building ----------------------------------------------------------------------------------

  @doc "Reads `<<...>>` as an expression."
  @spec build(State.t(), keyword(), [Macro.t()]) :: Eval.result()
  def build(state, meta, codes) do
    segments = Enum.map(codes, &segment/1)
    {values, state} = Eval.exprs(state, Enum.map(segments, & &1.value))
    state = State.at(state, meta)
    segments = segments |> Enum.zip(values) |> Enum.map(&literal_text/1)

    if Enum.all?(segments, fn {segment, _} -> text?(segment) end) do
      state =
        Enum.reduce(segments, state, fn {_, value}, state ->
          State.raise_if(state, Term.negate(Value.is(:B, value)), :not_a_binary)
        end)

      State.text(state, Enum.map(segments, &elem(&1, 1)))
    else
      from_bits(state, segments)
    end
  end

  # A segment whose bytes are known counts as text.
  defp literal_text(
         {%{size: nil, unit: nil, flags: []} = segment,
          %Value{known: {:literal, literal}} = value}
       ) do
    case {segment.kind, literal} do
      {:integer, byte} when is_integer(byte) ->
        text_segment(<<byte>>)

      {:utf8, char} when char in 0..0xD7FF or char in 0xE000..0x10FFFF ->
        text_segment(<<char::utf8>>)

      _ ->
        {segment, value}
    end
  end

  defp literal_text(pair), do: pair

  defp text_segment(bytes) do
    segment = %{value: bytes, kind: :binary, size: nil, unit: nil, flags: []}
    # The number of a literal belongs to a state, so the value is finished in `State.text/2`.
    {segment, Value.new({:B, [0]}, {:literal, bytes})}
  end

  defp text?(segment), do: segment.kind in @binary and segment.size == nil

  defp from_bits(state, segments) do
    {sizes, state} =
      Enum.map_reduce(segments, state, fn {segment, _}, state ->
        if segment.size == nil, do: {nil, state}, else: Eval.expr(state, segment.size)
      end)

    {values, state} =
      Enum.map_reduce(segments, state, fn {_, value}, state -> settle(state, value) end)

    taken = values ++ Enum.reject(sizes, &is_nil/1)
    shape = {:bits, Enum.map(segments, fn {segment, _} -> shape(segment) end)}

    {failures, state} =
      [segments, values, sizes]
      |> Enum.zip()
      |> Enum.map_reduce(state, fn {{segment, _}, value, size}, state ->
        fails(state, segment, value, size)
      end)

    state = State.raise_if(state, Term.any(failures), :not_a_binary)
    {number, state} = State.apply_unknown(state, shape, :Int, Enum.map(taken, & &1.term))

    whole =
      [segments, values, sizes]
      |> Enum.zip()
      |> Enum.map(fn {{segment, _}, value, size} -> whole?(segment, value, size) end)

    if Enum.all?(whole) do
      {Value.new({:B, [number]}), state}
    else
      {bytes?, state} =
        State.apply_unknown(state, {:whole_bytes, shape}, :Bool, Enum.map(taken, & &1.term))

      state = State.fact(state, {:"=>", [Term.negate(bytes?), {:=, [{:kind, [number]}, 5]}]})
      State.name_value(state, Value.new({:ite, [bytes?, {:B, [number]}, {:O, [number]}]}))
    end
  end

  defp settle(state, %Value{known: {:literal, bytes}}) when is_binary(bytes),
    do: State.literal(state, bytes)

  defp settle(state, value), do: {value, state}

  defp shape(segment), do: {segment.kind, segment.size != nil, segment.unit, segment.flags}

  # The condition under which a segment cannot be built.
  defp fails(state, %{kind: :integer} = segment, value, size) do
    if size == nil or size(segment, size) != nil,
      do: {Term.negate(Value.is(:I, value)), state},
      else: unknown_failure(state, segment, value, size)
  end

  defp fails(state, %{kind: kind, size: nil}, value, _) when kind in @binary do
    {Term.negate(Value.is(:B, value)), state}
  end

  defp fails(state, %{kind: kind, size: nil}, value, _) when kind in @bits do
    {Term.negate(Term.any([Value.is(:B, value), Types.other?(value, 5)])), state}
  end

  defp fails(state, segment, value, size), do: unknown_failure(state, segment, value, size)

  defp unknown_failure(state, segment, value, size) do
    terms = for %Value{term: term} <- [value, size], do: term
    State.apply_unknown(state, {:segment_fails, shape(segment)}, :Bool, terms)
  end

  defp whole?(%{kind: kind}, _, _) when kind in @utf, do: true
  defp whole?(%{kind: kind, size: nil}, _, _) when kind in @binary, do: true
  defp whole?(%{kind: :float, size: nil}, _, _), do: true
  defp whole?(%{kind: :integer, size: nil}, _, _), do: true
  defp whole?(%{kind: kind, size: nil}, value, _) when kind in @bits, do: Value.kind(value) == :B

  defp whole?(segment, _, size) do
    bits = size(segment, size)
    bits != nil and rem(bits, 8) == 0
  end

  # The number of bits, if it is written in the code.
  defp size(segment, %Value{known: {:literal, size}}) when is_integer(size) and size >= 0 do
    unit = segment.unit || if(segment.kind in @binary, do: 8, else: 1)
    size * unit
  end

  defp size(_, _), do: nil

  # -- Matching ----------------------------------------------------------------------------------

  @doc "Matches a value with `<<...>>`."
  @spec match(State.t(), Macro.t(), Value.t()) :: Pattern.result()
  def match(state, {:<<>>, _, codes} = pattern, value) do
    segments = codes |> Enum.map(&segment/1) |> join_literals()

    case {segments, value.known} do
      {[], _} ->
        literal(state, "", value)

      {[%{value: text}], _} when is_binary(text) ->
        literal(state, text, value)

      {[%{value: prefix}, rest], {:literal, text}} when is_binary(prefix) ->
        prefix(state, pattern, prefix, rest, [text], value)

      {[%{value: prefix}, rest], {:text, parts}} when is_binary(prefix) ->
        prefix(state, pattern, prefix, rest, parts, value)

      _ ->
        general(state, pattern, segments, value)
    end
  end

  defp literal(state, text, value) do
    {text, state} = State.literal(state, text)
    {Value.same(value, text), %{}, State.note_empty(state, value, text)}
  end

  # `"text" <> rest` against something that starts with known text.
  defp prefix(state, pattern, prefix, rest, [first | parts], value) do
    first = with %Value{known: {:literal, text}} <- first, do: text
    size = byte_size(prefix)

    case {first, rest} do
      {<<^prefix::binary-size(^size), left::binary>>, %{kind: kind, size: nil}}
      when kind in @binary ->
        {left, state} = State.literal(state, left)
        {left, state} = State.text(state, [left | parts])
        Pattern.match_all(state, [rest.value], [left])

      {text, _} when is_binary(text) and (parts == [] or byte_size(text) >= size) ->
        if String.starts_with?(text, prefix),
          do: general(state, pattern, nil, value),
          else: {false, names(pattern), state}

      _ ->
        general(state, pattern, nil, value)
    end
  end

  defp names(pattern), do: Map.new(Pattern.names(pattern), &{&1, State.nothing()})

  defp general(state, pattern, segments, value) do
    {:<<>>, _, codes} = pattern
    segments = segments || codes |> Enum.map(&segment/1) |> join_literals()
    env = state.env

    {text, calls, outer} =
      Identity.read(state.program, state.side, state.module, pattern, &is_map_key(env, &1))

    taken = [value.term | Enum.map(outer, &Map.fetch!(env, &1).term)]
    shape = {:pattern, text, calls}

    length = {:blen, [Term.field(:b, value.term)]}
    state = State.fact(state, {:>=, [length, 0]})
    {condition, state} = condition(state, segments, shape, taken, value, length)

    {variables, state} =
      pattern
      |> Pattern.names()
      |> Enum.with_index()
      |> Enum.map_reduce(state, fn {name, index}, state ->
        {term, state} = State.apply_unknown(state, {:taken, shape, index}, :V, taken)
        value = Value.new(term)
        type = segments |> Enum.find(&(variable(&1.value) == name)) |> type(value)
        {{name, value}, State.fact(state, type)}
      end)

    variables = Map.new(variables)
    state = rest_length(state, segments, condition, variables, length)
    {condition, variables, whole_text(state, segments, condition, variables, value)}
  end

  # The rest is as long as the whole without the segments before it.
  defp rest_length(state, segments, condition, variables, length) do
    {last, first} = List.pop_at(segments, -1)
    sizes = Enum.map(first, &bytes/1)

    with true <- text?(last) and Enum.all?(sizes),
         {:ok, rest} <- Map.fetch(variables, variable(last.value)) do
      whole = {:+, [{:blen, [Term.field(:b, rest.term)]}, Enum.sum(sizes)]}
      State.fact(state, Term.any([Term.negate(condition), Term.equal(length, whole)]))
    else
      _ -> state
    end
  end

  # Whole bytes that are only named fit whenever the length does.
  defp condition(state, segments, shape, taken, value, length) do
    {last, first} = List.pop_at(segments, -1)
    open_end? = text?(last) and named?(last)
    counted = if open_end?, do: first, else: segments

    if Enum.all?(counted, &named_bytes?/1) and all_different?(segments) do
      operator = if open_end?, do: :>=, else: :=
      size = counted |> Enum.map(&bytes/1) |> Enum.sum()
      {Term.all([Value.is(:B, value), {operator, [length, size]}]), state}
    else
      {fits, state} = State.apply_unknown(state, {:fits, shape}, :Bool, taken)
      state = State.note_unknown(state, :bytes)
      bits? = Term.any([Value.is(:B, value), Types.other?(value, 5)])
      least = for segment <- segments, size = bytes(segment), do: size
      enough = Term.any([Term.negate(Value.is(:B, value)), {:>=, [length, Enum.sum(least)]}])
      {condition, state} = State.name(state, Term.all([bits?, fits]), :Bool)
      {condition, State.fact(state, Term.any([Term.negate(condition), enough]))}
    end
  end

  defp named_bytes?(segment),
    do: segment.kind == :integer and named?(segment) and bytes(segment) != nil

  defp all_different?(segments) do
    names = for segment <- segments, name = variable(segment.value), name != :_, do: name
    names == Enum.uniq(names)
  end

  # What was taken apart as `"text" <> rest` is that text with that rest.
  defp whole_text(
         state,
         [%{value: prefix}, %{kind: kind, size: nil} = rest],
         condition,
         variables,
         value
       )
       when is_binary(prefix) and kind in @binary do
    case Map.fetch(variables, variable(rest.value)) do
      {:ok, left} ->
        {prefix, state} = State.literal(state, prefix)
        {joined, state} = State.text(state, [prefix, left])
        State.fact(state, Term.any([Term.negate(condition), Value.same(value, joined)]))

      :error ->
        state
    end
  end

  defp whole_text(state, _, _, _, _), do: state

  defp bytes(%{value: text}) when is_binary(text), do: byte_size(text)

  defp bytes(segment) do
    size = if is_integer(segment.size), do: Value.new(0, {:literal, segment.size})
    bits = if segment.kind == :integer and segment.size == nil, do: 8, else: size(segment, size)
    if bits != nil and rem(bits, 8) == 0, do: div(bits, 8)
  end

  defp named?(segment), do: variable(segment.value) != nil

  defp variable({:_, _, context}) when is_atom(context), do: :_

  defp variable({name, _, context} = variable) when is_atom(name) and is_atom(context),
    do: Reader.variable(variable)

  defp variable(_), do: nil

  # What a segment says about the value that it takes.
  defp type(nil, _), do: true
  defp type(%{kind: kind}, value) when kind in @binary, do: Value.is(:B, value)

  defp type(%{kind: kind}, value) when kind in @bits,
    do: Term.any([Value.is(:B, value), Types.other?(value, 5)])

  defp type(%{kind: :float}, value), do: Types.other?(value, 0)

  defp type(%{kind: kind}, value) when kind in @utf do
    Term.all([
      Value.is(:I, value),
      {:<=, [0, {:i, [value.term]}]},
      {:<=, [{:i, [value.term]}, 0x10FFFF]}
    ])
  end

  defp type(%{kind: :integer} = segment, value) do
    int = {:i, [value.term]}

    bits =
      if segment.size == nil,
        do: 8,
        else: is_integer(segment.size) && segment.size * (segment.unit || 1)

    low = if :signed in segment.flags, do: true, else: {:>=, [int, 0]}
    high = if bits && bits <= 64, do: {:<, [int, Bitwise.bsl(1, bits)]}, else: true
    Term.all([Value.is(:I, value), low, high])
  end

  # -- Segments ----------------------------------------------------------------------------------

  @spec segment(Macro.t()) :: segment()
  defp segment({:"::", _, [value, type]}) do
    default = if is_binary(value), do: :binary, else: :integer
    segment = read_type(type, %{value: value, kind: nil, size: nil, unit: nil, flags: []})
    %{segment | kind: segment.kind || default, flags: Enum.sort(segment.flags)}
  end

  defp segment(value) do
    kind = if is_binary(value) or match?({:<<>>, _, _}, value), do: :binary, else: :integer
    %{value: value, kind: kind, size: nil, unit: nil, flags: []}
  end

  defp read_type({:-, _, [left, right]}, segment), do: read_type(right, read_type(left, segment))
  defp read_type({:*, _, [size, unit]}, segment), do: %{segment | size: size, unit: unit}
  defp read_type({:size, _, [size]}, segment), do: %{segment | size: size}
  defp read_type({:unit, _, [unit]}, segment), do: %{segment | unit: unit}
  defp read_type(size, segment) when is_integer(size), do: %{segment | size: size}

  defp read_type({name, _, _}, segment)
       when name in @binary or name in @bits or name in @utf or name in [:integer, :float] do
    %{segment | kind: name}
  end

  # The usual flags say nothing that a plain segment does not.
  defp read_type({name, _, _}, segment) when name in [:unsigned, :big], do: segment
  defp read_type({name, _, _}, segment), do: %{segment | flags: [name | segment.flags]}

  # Literal bytes side by side are one literal.
  defp join_literals(segments) do
    segments
    |> Enum.map(&literal_segment/1)
    |> Enum.chunk_while([], &collect/2, &{:cont, Enum.reverse(&1), []})
    |> List.first([])
  end

  defp collect(%{value: text}, [%{value: before} | rest])
       when is_binary(text) and is_binary(before) do
    {:cont, [%{value: before <> text, kind: :binary, size: nil, unit: nil, flags: []} | rest]}
  end

  defp collect(segment, done), do: {:cont, [segment | done]}

  defp literal_segment(%{value: value, size: nil, unit: nil, flags: []} = segment) do
    case {segment.kind, value} do
      {kind, text} when kind in @binary and is_binary(text) -> segment
      {:integer, byte} when is_integer(byte) -> %{segment | value: <<byte>>, kind: :binary}
      {:utf8, text} when is_binary(text) -> %{segment | kind: :binary}
      _ -> segment
    end
  end

  defp literal_segment(segment), do: segment
end
