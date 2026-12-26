defmodule Sequent.Types do
  @moduledoc """
  Turns the types of a `@spec` into conditions on values.

  A type is used in two ways, with opposite needs.

  As an **assumption** about an argument, a part that is not understood is left out. The assumption gets
  weaker, which can lose a proof but never create one.

  As a **goal** for a result, a part that is not understood counts as not met, and is named. The goal gets
  stronger, which again can only lose a proof.

  A map type with named keys says that these keys are there and that their values have these types. It does not
  say that there are no other keys.
  """

  alias Sequent.Program
  alias Sequent.State
  alias Sequent.Term
  alias Sequent.Value

  @typedoc "A type in Erlang's abstract format, as it is stored in a `.beam` file."
  @type type :: tuple()

  @typedoc "Where a type was written: names in it are looked up there."
  @type scope :: %{side: Program.side(), module: module(), variables: map()}

  # A step into a value costs less when the value is known, because known values have an end. Types may have none.
  @deepest 56
  @step_known 1
  @step_unknown 8
  # Types of the standard library that are read as a type of this module.
  @binaries [{String, :t}, {String, :grapheme}, {String, :codepoint}, {:unicode, :unicode_binary}]

  @doc "The scope of a signature: its module, and the bounds of its `when` variables."
  @spec scope(Program.side(), module(), %{atom() => type()}) :: scope()
  def scope(side, module, bounds \\ %{}) do
    outer = %{side: side, module: module, variables: %{}}
    # A bound can mention other variables. One level of that is followed.
    inner = %{outer | variables: Map.new(bounds, fn {name, type} -> {name, {type, outer}} end)}
    %{outer | variables: Map.new(bounds, fn {name, type} -> {name, {type, inner}} end)}
  end

  @doc """
  A new value that can be anything the type allows.

  The value knows its type when it is a list, because a condition cannot say something about all elements.
  """
  @spec input(State.t(), type(), scope()) :: {Value.t(), State.t()}
  def input(state, type, scope) do
    {symbol, state} = State.fresh(state, :V)
    known = with {:ok, element} <- list_type(state, type, scope, 0), do: {:list_of, element}
    value = Value.new(symbol, if(known == :error, do: nil, else: known))
    {condition, state} = assume(state, type, value, scope)
    {value, State.fact(state, condition)}
  end

  @doc "A condition that holds for every value of the type. It may hold for others too."
  @spec assume(State.t(), type(), Value.t(), scope()) :: {Term.t(), State.t()}
  def assume(state, type, value, scope), do: read(state, type, value, scope, {:assume, 0})

  @doc """
  A condition that holds for a value only if it has the type, and the parts of the type that were not understood.

  With such parts, the condition can be false for a value that does have the type.
  """
  @spec require(State.t(), type(), Value.t(), scope()) :: {Term.t(), [type()], State.t()}
  def require(state, type, value, scope) do
    {condition, inner} = read(%{state | unchecked: []}, type, value, scope, {:require, 0})
    {condition, Enum.reverse(inner.unchecked), %{inner | unchecked: state.unchecked}}
  end

  # -- Reading a type ----------------------------------------------------------------------------

  defp read(state, type, _, _, {_, depth} = mode) when depth > @deepest,
    do: not_understood(state, type, mode)

  # One of two known values: each is looked at alone.
  defp read(state, type, %Value{known: {:either, condition, yes, no}}, scope, mode) do
    {yes, state} = read(state, type, yes, scope, mode)
    {no, state} = read(state, type, no, scope, mode)
    {Term.if_then(condition, yes, no), state}
  end

  defp read(state, {:ann_type, _, [_, type]}, value, scope, mode),
    do: read(state, type, value, scope, mode)

  defp read(state, {:var, _, name} = type, value, scope, mode) do
    case scope.variables do
      %{^name => {bound, scope}} -> read(state, bound, value, scope, deeper(mode, value))
      _ -> not_understood(state, type, mode)
    end
  end

  defp read(state, {:type, _, :union, types}, value, scope, mode) do
    {conditions, state} =
      Enum.map_reduce(types, state, &read(&2, &1, value, scope, deeper(mode, value)))

    {Term.any(conditions), state}
  end

  defp read(state, {:integer, _, _} = type, value, _, _), do: exactly(state, number(type), value)
  defp read(state, {:op, _, _, _} = type, value, _, _), do: exactly(state, number(type), value)
  defp read(state, {:op, _, _, _, _} = type, value, _, _), do: exactly(state, number(type), value)
  defp read(state, {:atom, _, atom}, value, _, _), do: exactly(state, atom, value)

  defp read(state, {:type, _, name, arguments} = type, value, scope, mode) do
    case builtin(name, arguments, value) do
      :unknown -> compound(state, type, value, scope, mode)
      condition -> {condition, state}
    end
  end

  defp read(
         state,
         {:remote_type, _, [{:atom, _, module}, {:atom, _, name}, arguments]} = type,
         value,
         scope,
         mode
       ) do
    cond do
      {module, name} in @binaries and arguments == [] ->
        {Value.is(:B, value), state}

      module == :elixir ->
        elixir_type(state, name, arguments, value, scope, mode)

      true ->
        named(state, type, value, {%{scope | module: module}, name, arguments, scope}, mode)
    end
  end

  defp read(state, {:user_type, _, name, arguments} = type, value, scope, mode) do
    named(state, type, value, {scope, name, arguments, scope}, mode)
  end

  defp read(state, type, _, _, mode), do: not_understood(state, type, mode)

  defp deeper({mode, depth}, %Value{known: nil}), do: {mode, depth + @step_unknown}
  defp deeper({mode, depth}, _), do: {mode, depth + @step_known}

  # The side that is safe for each use.
  defp not_understood(state, _, {:assume, _}), do: {true, state}

  defp not_understood(state, type, {:require, _}) do
    unchecked = if type in state.unchecked, do: state.unchecked, else: [type | state.unchecked]
    {false, %{state | unchecked: unchecked}}
  end

  defp exactly(state, literal, value) do
    {literal, state} = State.literal(state, literal)
    {Value.same(value, literal), state}
  end

  defp number({:integer, _, number}), do: number
  defp number({:op, _, :-, number}), do: -number(number)
  defp number({:op, _, :+, number}), do: number(number)
  defp number({:op, _, :-, a, b}), do: number(a) - number(b)
  defp number({:op, _, :+, a, b}), do: number(a) + number(b)
  defp number({:op, _, :*, a, b}), do: number(a) * number(b)
  defp number({:op, _, :bsl, a, b}), do: Bitwise.bsl(number(a), number(b))
  defp number({:op, _, :div, a, b}), do: div(number(a), number(b))
  defp number({:op, _, :rem, a, b}), do: rem(number(a), number(b))

  # -- Types with a name -------------------------------------------------------------------------

  # Follows a name to its definition. What is opaque to this module stays unknown.
  defp named(state, type, value, {there, name, arguments, here}, mode) do
    case Program.type(state.program, there.side, there.module, {name, length(arguments)}) do
      {_, _, :opaque} when there.module != here.module ->
        not_understood(state, type, mode)

      {definition, parameters, _} ->
        variables = parameters |> Enum.zip(Enum.map(arguments, &{&1, here})) |> Map.new()
        read(state, definition, value, %{there | variables: variables}, deeper(mode, value))

      nil ->
        not_understood(state, type, mode)
    end
  end

  # Types that Elixir adds without a module.
  defp elixir_type(state, :struct, [], value, _, mode) do
    {has_name, state} =
      field(state, :__struct__, {:type, 0, :atom, []}, value, %{variables: %{}}, mode)

    {Term.all([Value.is(:M, value), has_name]), state}
  end

  defp elixir_type(state, :as_boolean, [type], value, scope, mode),
    do: read(state, type, value, scope, mode)

  defp elixir_type(state, name, _, value, _, {:assume, _}) when name in [:keyword, :charlist],
    do: {list?(value), state}

  defp elixir_type(state, name, arguments, _, _, mode),
    do:
      not_understood(
        state,
        {:remote_type, 0, [{:atom, 0, :elixir}, {:atom, 0, name}, arguments]},
        mode
      )

  # -- Types without parts -----------------------------------------------------------------------

  # Which numbers of the case "other" stand for which kind of value. See the table in SQ.04.
  @others %{float: 0, pid: 1, fun: 2, function: 2, reference: 3, port: 4}

  defp builtin(name, [], _) when name in [:any, :term, :dynamic], do: true
  defp builtin(name, [], _) when name in [:none, :no_return], do: false
  defp builtin(:integer, [], value), do: Value.is(:I, value)
  defp builtin(:non_neg_integer, [], value), do: at_least(value, 0)
  defp builtin(:arity, [], value), do: between(value, 0, 255)
  defp builtin(:byte, [], value), do: between(value, 0, 255)
  defp builtin(:char, [], value), do: between(value, 0, 0x10FFFF)
  defp builtin(:pos_integer, [], value), do: at_least(value, 1)

  defp builtin(:neg_integer, [], value),
    do: Term.all([Value.is(:I, value), {:<, [int(value), 0]}])

  defp builtin(:range, [low, high], value), do: between(value, number(low), number(high))
  defp builtin(name, [], value) when name in [:atom, :module, :node], do: Value.is(:A, value)
  defp builtin(:boolean, [], value), do: boolean?(value)
  defp builtin(:number, [], value), do: Term.any([Value.is(:I, value), other?(value, 0)])
  defp builtin(:binary, [], value), do: Value.is(:B, value)

  defp builtin(:nonempty_binary, [], value),
    do: Term.all([Value.is(:B, value), {:>, [size(value), 0]}])

  defp builtin(:bitstring, [], value), do: Term.any([Value.is(:B, value), other?(value, 5)])
  defp builtin(nil, [], value), do: Value.is(:N, value)
  defp builtin(:tuple, :any, value), do: Value.is(:T, value)
  defp builtin(:map, :any, value), do: Value.is(:M, value)
  defp builtin(:fun, _, value), do: other?(value, @others.fun)

  defp builtin(name, [], value) when is_map_key(@others, name), do: other?(value, @others[name])

  defp builtin(:identifier, [], value) do
    Term.any([
      other?(value, @others.pid),
      other?(value, @others.reference),
      other?(value, @others.port)
    ])
  end

  defp builtin(:binary, [base, unit], value) do
    # Any other size is left out of a condition, so it would not be enough for a goal.
    if {number(base), number(unit)} == {0, 8}, do: Value.is(:B, value), else: :unknown
  end

  defp builtin(_, _, _), do: :unknown

  defp at_least(value, low), do: Term.all([Value.is(:I, value), {:>=, [int(value), low]}])

  defp between(value, low, high) do
    Term.all([Value.is(:I, value), {:<=, [low, int(value)]}, {:<=, [int(value), high]}])
  end

  defp int(value), do: Term.field(:i, value.term)
  defp size(value), do: {:blen, [Term.field(:b, value.term)]}
  defp list?(value), do: Term.any([Value.is(:N, value), Value.is(:C, value)])

  @doc "The value is `true` or `false`."
  @spec boolean?(Value.t()) :: Term.t()
  def boolean?(%Value{known: {:literal, literal}}), do: is_boolean(literal)
  def boolean?(%Value{known: {:boolean, _}}), do: true

  def boolean?(value) do
    if Value.kind(value) in [nil, :A],
      do: Term.any([Term.equal(value.term, {:A, [0]}), Term.equal(value.term, {:A, [1]})]),
      else: false
  end

  @doc """
  The value belongs to the case "other" and has this kind: 0 for floats, 1 for process ids, 2 for functions, 3 for
  references, 4 for ports and 5 for bitstrings that are not binaries.
  """
  @spec other?(Value.t(), 0..5) :: Term.t()
  def other?(%Value{known: {:function, _}}, kind), do: kind == 2
  def other?(%Value{known: {:literal, literal}}, kind), do: is_float(literal) and kind == 0

  def other?(value, kind) do
    Term.all([Value.is(:O, value), {:=, [{:kind, [Term.field(:o, value.term)]}, kind]}])
  end

  # -- Types with parts --------------------------------------------------------------------------

  defp compound(state, {:type, _, :binary, [_, _]}, value, _, {:assume, _}) do
    {Term.any([Value.is(:B, value), other?(value, 5)]), state}
  end

  defp compound(state, {:type, _, :tuple, types}, value, scope, mode) do
    case value.known do
      {:tuple, values} when length(values) == length(types) ->
        elements(state, Enum.zip(types, values), scope, mode)

      {:tuple, _} ->
        {false, state}

      _ ->
        if Value.kind(value) in [nil, :T] do
          parts = tuple_parts(value, length(types))
          {conditions, state} = elements(state, Enum.zip(types, parts.values), scope, mode)
          {Term.all([Value.is(:T, value), parts.condition, conditions]), state}
        else
          {false, state}
        end
    end
  end

  defp compound(state, {:type, _, name, arguments} = type, value, scope, mode)
       when name in [:list, :nonempty_list] do
    element = List.first(arguments) || {:type, 0, :any, []}
    empty = if name == :list, do: Value.is(:N, value), else: false
    {condition, state} = list(state, type, element, value, scope, mode)
    {Term.any([empty, condition]), state}
  end

  defp compound(state, {:type, _, :map, fields} = type, value, scope, mode) do
    {named, others} =
      Enum.split_with(fields, &match?({_, _, :map_field_exact, [{:atom, _, _}, _]}, &1))

    # An optional key, or a type for all keys, is a condition on every key of the map.
    {known, state} = if others == [], do: {true, state}, else: not_understood(state, type, mode)

    {conditions, state} =
      Enum.map_reduce(named, State.note_map(state, value), fn {_, _, _, [{:atom, _, key}, type]},
                                                              state ->
        field(state, key, type, value, scope, mode)
      end)

    {plain, state} = if named == [], do: not_a_struct(state, others, value), else: {true, state}
    {Term.all([known, Value.is(:M, value), plain | conditions]), state}
  end

  defp compound(state, {:type, _, :mfa, []}, value, scope, mode) do
    parts = [{:type, 0, :atom, []}, {:type, 0, :atom, []}, {:type, 0, :arity, []}]
    compound(state, {:type, 0, :tuple, parts}, value, scope, mode)
  end

  defp compound(state, {:type, _, :timeout, []}, value, scope, mode) do
    types = [{:type, 0, :non_neg_integer, []}, {:atom, 0, :infinity}]
    read(state, {:type, 0, :union, types}, value, scope, mode)
  end

  defp compound(state, type, _, _, mode), do: not_understood(state, type, mode)

  defp elements(state, pairs, scope, mode) do
    {conditions, state} =
      Enum.map_reduce(pairs, state, fn {type, value}, state ->
        read(state, type, value, scope, deeper(mode, value))
      end)

    {Term.all(conditions), state}
  end

  @doc "The elements of a tuple with some number of elements, and the condition that it has that many."
  @spec tuple_parts(Value.t(), non_neg_integer()) :: %{condition: Term.t(), values: [Value.t()]}
  def tuple_parts(value, size) do
    {parts, rest} =
      Enum.map_reduce(1..size//1, Term.field(:ts, value.term), fn _, elements ->
        {{Term.is(:TC, elements), Value.new(Term.field(:th, elements))},
         Term.field(:tt, elements)}
      end)

    {conditions, values} = Enum.unzip(parts)
    %{condition: Term.all([Term.all(conditions), Term.is(:TN, rest)]), values: values}
  end

  defp field(state, key, type, value, scope, mode) do
    {key, state} = State.literal(state, key)
    {present, field, state} = State.lookup(state, value, key)

    if present == false do
      {false, state}
    else
      {condition, state} = read(state, type, field, scope, deeper(mode, value))
      {Term.all([present, condition]), state}
    end
  end

  # Keys that can only be strings or integers leave no room for `:__struct__`.
  defp not_a_struct(state, fields, value) do
    if fields != [] and Enum.all?(fields, &plain_key?/1) do
      {name, state} = State.literal(state, :__struct__)
      {present, _, state} = State.lookup(state, value, name)
      {Term.negate(present), state}
    else
      {true, state}
    end
  end

  defp plain_key?({_, _, _, [{:type, _, name, []}, _]}),
    do: name in [:binary, :integer, :non_neg_integer, :pos_integer]

  defp plain_key?({_, _, _, [{:remote_type, _, [{:atom, _, module}, {:atom, _, name}, []]}, _]}),
    do: {module, name} in @binaries

  defp plain_key?(_), do: false

  # -- Lists -------------------------------------------------------------------------------------

  # As an assumption, the type is said of the first two elements. The rest is remembered in the value, and said
  # when a pattern takes the list apart.
  defp list(state, _, element, value, scope, {:assume, depth} = mode) do
    head = Value.new(Term.field(:hd, value.term))
    tail = Value.new(Term.field(:tl, value.term))
    {first, state} = read(state, element, head, scope, deeper(mode, value))

    {rest, state} =
      if depth < 2 * @step_unknown do
        list_type = {:type, 0, :list, [element]}
        read(state, list_type, tail, scope, {:assume, depth + 2 * @step_unknown})
      else
        {list?(tail), state}
      end

    {Term.all([Value.is(:C, value), first, rest]), state}
  end

  # As a goal, the list has to be known to its end, or to be known as a list of this very type.
  defp list(state, type, element, value, scope, mode) do
    case value.known do
      {:cons, head, tail} ->
        {first, state} = read(state, element, head, scope, deeper(mode, value))
        {rest, state} = read(state, {:type, 0, :list, [element]}, tail, scope, mode)
        {Term.all([first, rest]), state}

      {:literal, _} ->
        {false, state}

      {:list_of, {^element, ^scope}} ->
        {Value.is(:C, value), state}

      _ ->
        if Value.kind(value) in [nil, :C, :N],
          do: not_understood(state, type, mode),
          else: {false, state}
    end
  end

  defp list_type(_, _, _, depth) when depth > 7, do: :error

  defp list_type(state, type, scope, depth) do
    case type do
      {:ann_type, _, [_, type]} ->
        list_type(state, type, scope, depth + 1)

      {:type, _, name, [element]} when name in [:list, :nonempty_list] ->
        {:ok, {element, scope}}

      {:user_type, _, name, arguments} ->
        named_list(state, scope, name, arguments, scope, depth)

      {:remote_type, _, [{_, _, :elixir}, _, _]} ->
        :error

      {:remote_type, _, [{_, _, m}, {_, _, name}, arguments]} ->
        named_list(state, %{scope | module: m}, name, arguments, scope, depth)

      _ ->
        :error
    end
  end

  defp named_list(state, there, name, arguments, here, depth) do
    case Program.type(state.program, there.side, there.module, {name, length(arguments)}) do
      {_, _, :opaque} ->
        :error

      nil ->
        :error

      {type, parameters, _} ->
        variables = parameters |> Enum.zip(Enum.map(arguments, &{&1, here})) |> Map.new()
        list_type(state, type, %{there | variables: variables}, depth + 1)
    end
  end
end
