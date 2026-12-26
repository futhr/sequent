defmodule Sequent.Eval.Pattern do
  @moduledoc """
  Matches values with patterns.

  A match gives a condition and the variables that the pattern names. A pattern that is not understood may match or
  not, and what it names can be anything.
  """

  alias Sequent.Eval
  alias Sequent.Eval.Bits
  alias Sequent.Reader
  alias Sequent.State
  alias Sequent.Term
  alias Sequent.Types
  alias Sequent.Value

  @type variables :: %{term() => Value.t()}
  @type result :: {Term.t(), variables(), State.t()}

  @doc "Matches each value with the pattern in the same position. A name used twice must stand for one value."
  @spec match_all(State.t(), [Macro.t()], [Value.t()]) :: result()
  def match_all(state, patterns, values) do
    patterns
    |> Enum.zip(values)
    |> Enum.reduce({true, %{}, state}, fn {pattern, value}, result ->
      join(result, pattern, value)
    end)
  end

  defp join({condition, variables, state}, pattern, value) do
    {next, more, state} = match(state, pattern, value)

    same =
      for {name, value} <- variables, is_map_key(more, name), do: Value.same(value, more[name])

    {Term.all([condition, next | same]), Map.merge(variables, more), state}
  end

  defp match(state, {:_, _, context}, _) when is_atom(context), do: {true, %{}, state}

  defp match(state, {name, _, context} = variable, value)
       when is_atom(name) and is_atom(context) do
    {true, %{Reader.variable(variable) => value}, state}
  end

  defp match(state, {:^, _, [variable]}, value) do
    {:ok, pinned} = State.variable(state, variable)
    state = state |> State.note_map(value) |> State.note_map(pinned)
    {Value.same(value, pinned), %{}, state}
  end

  defp match(state, {:=, _, [left, right]}, value),
    do: match_all(state, [left, right], [value, value])

  defp match(state, {:{}, _, patterns}, value), do: tuple(state, patterns, value)
  defp match(state, {left, right}, value), do: tuple(state, [left, right], value)

  defp match(state, [], value), do: {Value.is(:N, value), %{}, state}

  defp match(state, [{:|, _, [head, tail]}], value), do: cons(state, head, tail, value)
  defp match(state, [head | tail], value), do: cons(state, head, tail, value)

  # `%name{}` takes the name of the struct, which is always an atom.
  defp match(state, {:%, _, [struct, {:%{}, meta, pairs}]}, value) do
    {condition, variables, state} =
      match(state, {:%{}, meta, [{:__struct__, struct} | pairs]}, value)

    if is_atom(struct) do
      {condition, variables, state}
    else
      {key, state} = State.literal(state, :__struct__)
      {_, name, state} = State.lookup(state, value, key)
      {Term.all([condition, Value.is(:A, name)]), variables, state}
    end
  end

  defp match(state, {:%{}, _, pairs}, value) do
    result = {Value.is(:M, value), %{}, state |> Types.open(value) |> State.note_map(value)}

    Enum.reduce(pairs, result, fn {key, pattern}, {condition, variables, state} ->
      {key, state} = key(state, key)
      {present, field, state} = State.lookup(state, value, key)
      join({Term.all([condition, present]), variables, state}, pattern, field)
    end)
  end

  defp match(state, {:<<>>, _, _} = pattern, value), do: Bits.match(state, pattern, value)

  defp match(state, {:-, _, [number]}, value) when is_number(number),
    do: literal(state, -number, value)

  defp match(state, {:+, _, [number]}, value) when is_number(number),
    do: literal(state, number, value)

  defp match(state, pattern, value)
       when is_number(pattern) or is_atom(pattern) or is_binary(pattern) do
    literal(state, pattern, value)
  end

  defp match(state, pattern, _), do: maybe(state, pattern)

  defp literal(state, literal, value) do
    {literal, state} = State.literal(state, literal)
    {Value.same(value, literal), %{}, State.note_empty(state, value, literal)}
  end

  defp key(state, {:^, _, [variable]}) do
    {:ok, value} = State.variable(state, variable)
    {value, state}
  end

  defp key(state, key), do: Eval.expr(state, key)

  defp tuple(state, patterns, %Value{known: {:tuple, values}}) do
    if length(values) == length(patterns),
      do: match_all(state, patterns, values),
      else: {false, nothing(patterns), state}
  end

  defp tuple(state, patterns, value) do
    if Value.kind(value) in [nil, :T] do
      state = Types.open(state, value)
      parts = Types.tuple_parts(value, length(patterns))
      {condition, variables, state} = match_all(state, patterns, parts.values)
      {Term.all([Value.is(:T, value), parts.condition, condition]), variables, state}
    else
      {false, nothing(patterns), state}
    end
  end

  @doc "The condition that a value is a tuple with two elements, and these elements."
  @spec pair(Value.t()) :: {Term.t(), {Value.t(), Value.t()}}
  def pair(%Value{known: {:tuple, [left, right]}}), do: {true, {left, right}}

  def pair(value) do
    %{condition: condition, values: [left, right]} = Types.tuple_parts(value, 2)
    {Term.all([Value.is(:T, value), condition]), {left, right}}
  end

  defp cons(state, head, tail, %Value{known: {:cons, first, rest}}) do
    match_all(state, [head, tail], [first, rest])
  end

  defp cons(state, head, tail, value) do
    if Value.kind(value) in [nil, :C] do
      {first, rest, state} = take_apart(state, value)
      {condition, variables, state} = match_all(state, [head, tail], [first, rest])
      {Term.all([Value.is(:C, value), condition]), variables, state}
    else
      {false, nothing([head, tail]), state}
    end
  end

  @doc "The head and the tail of a value that is a list with elements. What its type says about them is added."
  @spec take_apart(State.t(), Value.t()) :: {Value.t(), Value.t(), State.t()}
  def take_apart(state, %Value{known: {:cons, head, tail}}), do: {head, tail, state}

  def take_apart(state, value) do
    head = Value.new(Term.field(:hd, value.term))
    tail = Value.new(Term.field(:tl, value.term), value.known)

    case value.known do
      {:list_of, type} ->
        {of_type, state} = Types.assume(state, type, head)
        head = Types.typed(state.program, type, head.term)
        list? = Term.any([Term.is(:N, tail.term), Term.is(:C, tail.term)])
        empty_or = Term.negate(Value.is(:C, value))
        {head, tail, State.fact(state, Term.any([empty_or, Term.all([of_type, list?])]))}

      _ ->
        {head, %{tail | known: nil}, Types.open(state, value)}
    end
  end

  # A pattern that cannot match still names its variables.
  defp nothing(patterns), do: Map.new(names(patterns), &{&1, State.nothing()})

  defp maybe(state, pattern) do
    {condition, state} = State.unknown_condition(state, :pattern)

    {variables, state} =
      Enum.map_reduce(names(pattern), state, fn name, state ->
        {symbol, state} = State.fresh(state, :V)
        {{name, Value.new(symbol)}, state}
      end)

    {condition, Map.new(variables), state}
  end

  @doc "The variables that a pattern names."
  @spec names(Macro.t()) :: [term()]
  def names(pattern) do
    pattern |> names([]) |> Enum.reverse() |> Enum.uniq()
  end

  defp names({:^, _, _}, names), do: names
  defp names({:"::", _, [value, _]}, names), do: names(value, names)
  defp names({:_, _, context}, names) when is_atom(context), do: names

  defp names({name, _, context} = variable, names) when is_atom(name) and is_atom(context) do
    [Reader.variable(variable) | names]
  end

  defp names({_, _, parts}, names), do: names(parts, names)
  defp names({left, right}, names), do: names(right, names(left, names))
  defp names(parts, names) when is_list(parts), do: Enum.reduce(parts, names, &names/2)
  defp names(_, names), do: names
end
