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

  alias Sequent.Eval.Call
  alias Sequent.Primitives.Lists
  alias Sequent.Program
  alias Sequent.State
  alias Sequent.Term
  alias Sequent.Types.Form
  alias Sequent.Value

  # A step into a value costs less when the value is known, because known values have an end. Types may have none.
  @deepest 56
  # A type that contains itself, such as `Macro.t()`, has a great many parts at that depth. Only so many are read.
  @parts 200
  @step_known 1
  @step_unknown 8
  # Tuples inside tuples are taken apart in advance down to here.
  @deepest_tuple 3

  # Which numbers of the case "other" stand for which kind of value. See the table in SQ.04.
  @others %{float: 0, pid: 1, function: 2, reference: 3, port: 4, bits: 5}

  @doc """
  A new value that can be anything the type allows.

  The value remembers its type where a condition cannot say all of it, as for the elements of a list.
  """
  @spec input(State.t(), Form.typed()) :: {Value.t(), State.t()}
  def input(state, type) do
    {symbol, state} = State.fresh(state, :V)
    value = typed(state.program, type, symbol)
    {condition, state} = assume(state, type, value)
    {value, State.fact(state, condition)}
  end

  @doc """
  A value of this type, given its term. It must be certain that the term has the type, or that it does not matter.
  """
  @spec typed(Program.t(), Form.typed(), Term.t()) :: Value.t()
  def typed(program, type, term), do: typed(program, type, term, 0)

  defp typed(program, type, term, depth) do
    known =
      case Form.of(program, type) do
        {:literal, literal} ->
          {:literal, literal}

        {:list, element, _} ->
          {:list_of, element}

        {:map, _, _} ->
          {:map_of, type}

        {:tuple, types} when depth < @deepest_tuple ->
          parts = tuple_parts(Value.new(term), length(types)).values

          {:tuple,
           types
           |> Enum.zip(parts)
           |> Enum.map(fn {type, part} -> typed(program, type, part.term, depth + 1) end)}

        _ ->
          nil
      end

    Value.new(term, known)
  end

  @doc """
  What the type of a map says about one of its keys, given what `Sequent.State.lookup/3` found for it.
  """
  @spec field(State.t(), Form.typed(), Value.t(), Term.t(), Value.t()) ::
          {Term.t(), Value.t(), State.t()}
  def field(state, map_type, key, present, value) do
    {:map, named, others} = Form.of(state.program, map_type)

    case {key.known, others} do
      {{:literal, name}, _} ->
        case List.keyfind(named, name, 0) do
          {_, type, :required} -> state |> State.fact(present) |> field_value(type, true, value)
          {_, type, :optional} -> field_value(state, type, present, value)
          nil -> other_field(state, others, key, present, value)
        end

      {_, _} when named == [] ->
        other_field(state, others, key, present, value)

      _ ->
        {present, value, state}
    end
  end

  defp other_field(state, [{key_type, type}], key, present, value) do
    {fits, state} = assume(state, key_type, key)
    field_value(State.fact(state, Term.any([Term.negate(present), fits])), type, present, value)
  end

  defp other_field(state, _, _, present, value), do: {present, value, state}

  defp field_value(state, type, present, value) do
    {fits, state} = assume(state, type, value)

    {present, typed(state.program, type, value.term),
     State.fact(state, Term.any([Term.negate(present), fits]))}
  end

  @doc "The type of the pairs of a map in which every key and every value has one declared type, or `nil`."
  @spec pair(Program.t(), Value.t()) :: {Form.typed(), Form.typed()} | nil
  def pair(program, %Value{known: {:map_of, type}}) do
    case Form.of(program, type) do
      {:map, [], [pair]} -> pair
      _ -> nil
    end
  end

  def pair(_, _), do: nil

  @doc "A condition that holds for every value of the type. It may hold for others too."
  @spec assume(State.t(), Form.typed(), Value.t()) :: {Term.t(), State.t()}
  def assume(state, type, value),
    do: read(%{state | type_parts: @parts}, type, value, {:assume, 0})

  @doc """
  A condition that holds for a value only if it has the type, and the parts of the type that were not understood.

  With such parts, the condition can be false for a value that does have the type.
  """
  @spec require(State.t(), Form.typed(), Value.t()) :: {Term.t(), [Form.type()], State.t()}
  def require(state, type, value) do
    {condition, inner} =
      read(%{state | unchecked: [], type_parts: @parts}, type, value, {:require, 0})

    {condition, Enum.reverse(inner.unchecked), %{inner | unchecked: state.unchecked}}
  end

  @doc """
  Like `require/3`, for something that is to be proved.

  This one can say more about lists, by naming an element for which it would be wrong. Such a condition must not be used
  as something that is known.
  """
  @spec goal(State.t(), Form.typed(), Value.t()) :: {Term.t(), [Form.type()], State.t()}
  def goal(state, type, value) do
    {condition, inner} =
      read(%{state | unchecked: [], type_parts: @parts}, type, value, {:goal, 0})

    {condition, Enum.reverse(inner.unchecked), %{inner | unchecked: state.unchecked}}
  end

  # -- Reading a type ----------------------------------------------------------------------------

  # One of two known values: each is looked at alone.
  defp read(state, type, %Value{known: {:either, condition, yes, no}}, mode) do
    {yes, state} = read(state, type, yes, mode)
    {no, state} = read(state, type, no, mode)
    {Term.if_then(condition, yes, no), state}
  end

  defp read(state, type, _, {_, depth} = mode) when depth > @deepest or state.type_parts == 0,
    do: not_understood(state, part(type), mode)

  defp read(state, type, %Value{known: {:map_of, known}} = value, mode)
       when elem(mode, 0) != :assume do
    if Form.within?(state.program, known, type),
      do: {true, state},
      else: read_form(state, type, value, mode)
  end

  defp read(state, type, value, mode), do: read_form(state, type, value, mode)

  defp read_form(state, type, value, mode) do
    state = %{state | type_parts: state.type_parts - 1}
    shape(state, {type, Form.of(state.program, type)}, value, mode)
  end

  defp shape(state, {_, {:union, types}}, value, mode) do
    {conditions, state} =
      Enum.map_reduce(types, state, &read(&2, &1, value, deeper(mode, value)))

    {Term.any(conditions), state}
  end

  defp shape(state, {_, {:partly, _, wider, _}}, value, {:assume, _} = mode),
    do: read(state, wider, value, deeper(mode, value))

  defp shape(state, {_, {:partly, part, _, narrower}}, value, mode) do
    {_, state} = not_understood(state, part, mode)
    read(state, narrower, value, deeper(mode, value))
  end

  defp shape(state, {_, {:made, _, _, _}}, _, mode),
    do: not_understood(state, {:type, 0, :term, []}, mode)

  defp shape(state, {_, {:literal, literal}}, value, _) do
    {literal, state} = State.literal(state, literal)
    {Value.same(value, literal), state}
  end

  defp shape(state, {_, {:list, element, nonempty?}}, value, mode) do
    empty = if nonempty?, do: false, else: Value.is(:N, value)
    {condition, state} = list(state, element, value, mode)
    {Term.any([empty, condition]), state}
  end

  defp shape(state, {_, {:tuple, types}}, value, mode), do: tuple(state, types, value, mode)

  defp shape(state, {type, {:map, named, others}}, value, mode),
    do: map(state, {type, named, others}, value, mode)

  defp shape(state, {_, :struct}, value, mode) do
    {has_name, state} = named(state, {:__struct__, {:form, :atom}, :required}, value, mode)
    {Term.all([Value.is(:M, value), has_name]), state}
  end

  defp shape(state, {type, {:bits, base, unit}}, value, mode),
    do: bits(state, type, {base, unit}, value, mode)

  defp shape(state, {_, form}, value, _), do: {simple(form, value), state}

  defp deeper({mode, depth}, %Value{known: nil}), do: {mode, depth + @step_unknown}
  defp deeper({mode, depth}, _), do: {mode, depth + @step_known}

  # The side that is safe for each use.
  defp not_understood(state, _, {:assume, _}), do: {true, state}

  defp not_understood(state, part, _) do
    unchecked = if part in state.unchecked, do: state.unchecked, else: [part | state.unchecked]
    {false, %{state | unchecked: unchecked}}
  end

  # -- Types without parts -----------------------------------------------------------------------

  defp simple(:any, _), do: true
  defp simple(:none, _), do: false
  defp simple(:atom, value), do: Value.is(:A, value)
  defp simple(:tuple, value), do: Value.is(:T, value)
  defp simple(:map, value), do: Value.is(:M, value)
  defp simple({:function, _, _}, value), do: other?(value, @others.function)
  defp simple(form, value) when is_map_key(@others, form), do: other?(value, @others[form])

  defp simple({:integer, low, high}, value) do
    int = Term.field(:i, value.term)
    low = if low, do: {:>=, [int, low]}, else: true
    high = if high, do: {:<=, [int, high]}, else: true
    Term.all([Value.is(:I, value), low, high])
  end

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

  # The length of a binary is known. That of another bitstring is not.
  defp bits(state, _, {0, 1}, value, _),
    do: {Term.any([Value.is(:B, value), other?(value, @others.bits)]), state}

  defp bits(state, _, {base, unit}, value, _) when rem(base, 8) == 0 and unit in [0, 8] do
    operator = if unit == 0, do: :=, else: :>=
    size = {operator, [{:blen, [Term.field(:b, value.term)]}, div(base, 8)]}
    {Term.all([Value.is(:B, value), if(base == 0 and unit == 8, do: true, else: size)]), state}
  end

  defp bits(state, _, _, value, {:assume, _} = mode), do: bits(state, nil, {0, 1}, value, mode)
  defp bits(state, type, _, _, mode), do: not_understood(state, part(type), mode)

  # -- Tuples and maps ---------------------------------------------------------------------------

  defp tuple(state, types, %Value{known: {:tuple, values}} = value, mode) do
    if length(values) == length(types),
      do: elements(state, Enum.zip(types, values), deeper(mode, value)),
      else: {false, state}
  end

  defp tuple(state, types, value, mode) do
    if Value.kind(value) in [nil, :T] do
      parts = tuple_parts(value, length(types))
      {conditions, state} = elements(state, Enum.zip(types, parts.values), deeper(mode, value))
      {Term.all([Value.is(:T, value), parts.condition, conditions]), state}
    else
      {false, state}
    end
  end

  defp elements(state, pairs, mode) do
    {conditions, state} =
      Enum.map_reduce(pairs, state, fn {type, value}, state -> read(state, type, value, mode) end)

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

  defp map(state, {type, named, others}, value, mode) do
    state = State.note_map(state, value)
    {conditions, state} = Enum.map_reduce(named, state, &named(&2, &1, value, mode))
    {rest, state} = other_fields(state, {type, named, others}, value, mode)
    {plain, state} = if named == [], do: not_a_struct(state, others, value), else: {true, state}
    {Term.all([Value.is(:M, value), plain, rest | conditions]), state}
  end

  defp named(state, {key, type, need}, value, mode) do
    {key, state} = State.literal(state, key)
    {present, field, state} = State.lookup(state, value, key)

    {condition, state} =
      if present == false, do: {false, state}, else: read(state, type, field, deeper(mode, value))

    if need == :required,
      do: {Term.all([present, condition]), state},
      else: {Term.any([Term.negate(present), condition]), state}
  end

  # A type for all keys is a condition on every key. That can be said only when the keys are known.
  defp other_fields(state, {_, _, []}, _, _), do: {true, state}
  defp other_fields(state, _, _, {:assume, _}), do: {true, state}

  defp other_fields(state, {_, named, others}, %Value{known: {:map, fields}} = value, mode) do
    fields = Map.drop(fields, Enum.map(named, &elem(&1, 0)))

    {conditions, state} =
      Enum.map_reduce(fields, state, fn {key, field}, state ->
        {key, state} = State.literal(state, key)
        pairs = Enum.map(others, fn {key_type, type} -> [{key_type, key}, {type, field}] end)
        {fits, state} = Enum.map_reduce(pairs, state, &elements(&2, &1, deeper(mode, value)))
        {Term.any(fits), state}
      end)

    {Term.all(conditions), state}
  end

  # Fields that were written into another map, and then the other map.
  defp other_fields(state, {type, named, others}, %Value{known: {:changed, map, fields}}, mode) do
    {written, state} =
      other_fields(state, {type, named, others}, %{map | known: {:map, fields}}, mode)

    named =
      Enum.uniq_by(named ++ for({key, _} <- fields, do: {key, nil, :optional}), &elem(&1, 0))

    {rest, state} = other_fields(state, {type, named, others}, map, mode)
    {Term.all([written, rest]), state}
  end

  # The names do not matter here: they were looked at one by one.
  defp other_fields(state, {type, named, others}, %Value{known: {:map_of, known}}, mode) do
    {:map, known_named, known_others} = Form.of(state.program, known)
    rest = Enum.reject(known_named, fn {key, _, _} -> List.keymember?(named, key, 0) end)

    if known_others != [] and
         Form.within?(
           state.program,
           {:form, {:map, rest, known_others}},
           {:form, {:map, [], others}}
         ),
       do: {true, state},
       else: not_understood(state, part(type), mode)
  end

  defp other_fields(state, {type, _, _}, _, mode), do: not_understood(state, part(type), mode)

  # Keys that can only be strings or integers leave no room for `:__struct__`.
  defp not_a_struct(state, others, value) do
    if others != [] and Enum.all?(others, fn {key, _} -> never_atom?(state.program, key) end) do
      {name, state} = State.literal(state, :__struct__)
      {present, _, state} = State.lookup(state, value, name)
      {Term.negate(present), state}
    else
      {true, state}
    end
  end

  defp never_atom?(program, type) do
    case Form.of(program, type) do
      {kind, _, _} when kind in [:bits, :integer, :list] -> true
      {:tuple, _} -> true
      _ -> false
    end
  end

  # -- Lists -------------------------------------------------------------------------------------

  # As an assumption, the type is said of the first two elements. The rest is remembered in the value, and said
  # when a pattern takes the list apart.
  defp list(state, element, value, {:assume, depth} = mode) do
    head = typed(state.program, element, Term.field(:hd, value.term))
    tail = Value.new(Term.field(:tl, value.term))
    {first, state} = read(state, element, %{head | known: nil}, deeper(mode, value))

    {rest, state} =
      if depth < 2 * @step_unknown,
        do:
          read(
            state,
            {:form, {:list, element, false}},
            tail,
            {:assume, depth + 2 * @step_unknown}
          ),
        else: {Term.any([Value.is(:N, tail), Value.is(:C, tail)]), state}

    {Term.all([Value.is(:C, value), first, rest]), state}
  end

  # As a goal, the list has to be known to its end, or to be known as a list of this very type.
  defp list(state, element, value, mode) do
    case value.known do
      {:cons, head, tail} ->
        {first, state} = read(state, element, head, deeper(mode, value))
        {rest, state} = read(state, {:form, {:list, element, false}}, tail, mode)
        {Term.all([first, rest]), state}

      {:literal, _} ->
        {false, state}

      {:list_of, {:form, {:made, how, collection, function}}} when elem(mode, 0) == :goal ->
        {item, possible, state} = Lists.some_element(state, collection)
        {made, raised, state} = Call.aside(state, function, [item])
        wanted = if how == :each, do: element, else: {:form, {:list, element, false}}
        {fits, state} = read(state, wanted, made, deeper(mode, value))
        {Term.all([Value.is(:C, value), Term.any([Term.negate(possible), raised, fits])]), state}

      {:list_of, known} ->
        if Form.within?(state.program, known, element),
          do: {Value.is(:C, value), state},
          else: not_understood(state, {:type, 0, :list, [part(element)]}, mode)

      _ ->
        if Value.kind(value) in [nil, :C, :N],
          do: not_understood(state, {:type, 0, :list, [part(element)]}, mode),
          else: {false, state}
    end
  end

  # What a message shows for a type.
  defp part({:form, _}), do: {:type, 0, :term, []}
  defp part({type, _}), do: type
end
