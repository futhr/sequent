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

  ## Types without an end

  A list can have any length, and a tree any depth. No condition can say all of that. So such a type gets a name: an
  unknown yes-or-no function that stands for "has this type". Two things are said about it, each for the values that the
  program takes apart or puts together:

    * a value that has the type has parts that fit;
    * a value with parts that fit has the type.

  Both hold for the real meaning of the type, so nothing wrong can follow from them. `Enumerable.t()` gets a name for another
  reason, see `Sequent.Types.Form.named?/2`.
  """

  alias Sequent.Eval
  alias Sequent.Eval.Call
  alias Sequent.Primitives.Lists
  alias Sequent.Program
  alias Sequent.Reader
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
    {value, condition, state} = some(state, type)
    {value, State.fact(state, condition)}
  end

  @doc "Like `input/2`, but the condition that the value has the type is given, and not said as a fact."
  @spec some(State.t(), Form.typed()) :: {Value.t(), Term.t(), State.t()}
  def some(state, type) do
    {value, state} =
      case Form.of(state.program, type) do
        # The kind is known at once, so arithmetic on it needs no case for floats.
        {:integer, _, _} ->
          {number, state} = State.fresh(state, :Int)
          {Value.new({:I, [number]}), state}

        _ ->
          {symbol, state} = State.fresh(state, :V)
          {typed(state.program, type, symbol), state}
      end

    {condition, state} = assume(state, type, value)
    {shape, state} = said(state, value)
    {value, Term.all([shape, condition]), state}
  end

  # What is known about a value is not asked about, so it would never be said in a question. But the same value can come back
  # as a part of another one, about which nothing is known.
  defp said(state, %Value{known: {:map_of, _}, term: term}), do: {Term.is(:M, term), state}

  defp said(state, %Value{known: {:literal, literal}, term: term}) do
    {value, state} = State.literal(state, literal)
    {Term.equal(term, value.term), state}
  end

  defp said(state, %Value{known: {:tuple, values}, term: term}) do
    {conditions, state} = Enum.map_reduce(values, state, &said(&2, &1))
    size = tuple_parts(Value.new(term), length(values)).condition
    {Term.all([Term.is(:T, term), size | conditions]), state}
  end

  defp said(state, _), do: {true, state}

  @doc """
  The same value, taken to be any pure function that returns for all arguments of its type. When the type is not written
  as `(... -> ...)`, nothing changes.
  """
  @spec given(Value.t(), Form.typed()) :: Value.t()
  def given(value, {{:type, _, :fun, [{:type, _, :product, types}, result]}, scope}) do
    %{value | known: {:function, {:given, Enum.map(types, &{&1, scope}), {result, scope}}}}
  end

  def given(value, _), do: value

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

        {:made, how, source, _} when how in [:kept, :left] ->
          type = Value.type_of_elements(source)
          if type, do: typed(program, type, term, depth).known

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

  @doc "The module of a struct, if the value is known to be one, or if its type says so."
  @spec struct_of(Program.t(), Value.t()) :: module() | nil
  def struct_of(program, %Value{known: {:map_of, type}}) do
    with {:map, named, _} <- Form.of(program, type),
         {_, name, :required} <- List.keyfind(named, :__struct__, 0),
         {:literal, module} when is_atom(module) <- Form.of(program, name),
         do: module,
         else: (_ -> nil)
  end

  def struct_of(program, %Value{known: {:changed, map, changed}}) do
    case changed do
      %{__struct__: %{known: {:literal, module}}} when is_atom(module) -> module
      %{__struct__: _} -> nil
      _ -> struct_of(program, map)
    end
  end

  def struct_of(_, %Value{known: {:map, %{__struct__: %{known: {:literal, module}}}}})
      when is_atom(module),
      do: module

  def struct_of(_, _), do: nil

  @doc "A condition that holds for every value of the type. It may hold for others too."
  @spec assume(State.t(), Form.typed(), Value.t()) :: {Term.t(), State.t()}
  def assume(state, type, value), do: read(with_parts(state), type, value, {:assume, 0})

  @doc """
  Says what is known about the parts of a value, before it is taken apart.

  Nothing happens for a value of which no type with a name is known.
  """
  @spec open(State.t(), Value.t()) :: State.t()
  def open(state, %Value{known: nil} = value) do
    state.types.members
    |> Map.get(value.term, %{})
    |> Enum.reduce(state, fn {_, type}, state ->
      {_, state} = member(with_parts(state), type, value, {:assume, 0})
      state
    end)
  end

  def open(state, _), do: state

  defp with_parts(state), do: put_types(state, parts: @parts)
  defp put_types(state, changes), do: %{state | types: Map.merge(state.types, Map.new(changes))}

  @doc """
  A condition that a value has the type, and the parts of the type that were not understood.

  With such parts, the condition can be false for a value that does have the type. If the type is one of a function, the condition is
  about some arguments that have a name. If it can be proved, the function has the type. It must not be used as something that is
  known, only as what something else depends on.
  """
  @spec require(State.t(), Form.typed(), Value.t()) :: {Term.t(), [Form.type()], State.t()}
  def require(state, type, value) do
    checked(state, type, value, :require)
  end

  @doc """
  Like `require/3`, for something that is to be proved.

  This one can say more about lists, by naming an element for which it would be wrong.
  """
  @spec goal(State.t(), Form.typed(), Value.t()) :: {Term.t(), [Form.type()], State.t()}
  def goal(state, type, value) do
    checked(state, type, value, :goal)
  end

  @doc """
  Is it known without any question that a value has a type? This is so for a list whose elements have a type that is as
  narrow. `false` means that it is not known.
  """
  @spec sure?(State.t(), Form.typed(), Value.t()) :: boolean()
  def sure?(state, type, value) do
    with known when known != nil <- Value.type_of_elements(value),
         {:list, element, false} <- Form.of(state.program, type) do
      Form.within?(state.program, known, element)
    else
      _ -> false
    end
  end

  defp checked(state, type, value, mode) do
    {condition, inner} =
      read(put_types(state, unchecked: [], parts: @parts), type, value, {mode, 0})

    {condition, Enum.reverse(inner.types.unchecked),
     put_types(inner, unchecked: state.types.unchecked)}
  end

  # -- Reading a type ----------------------------------------------------------------------------

  # Every value fits, however large it is. So this comes before anything that has a limit.
  defp read(state, {:form, :any}, _, _), do: {true, state}
  defp read(state, {{:type, _, any, []}, _}, _, _) when any in [:term, :any], do: {true, state}

  # One of two known values: each is looked at alone.
  defp read(state, type, %Value{known: {:either, condition, yes, no}}, mode) do
    {yes, state} = read(state, type, yes, mode)
    {no, state} = read(state, type, no, mode)
    {Term.if_then(condition, yes, no), state}
  end

  defp read(state, type, _, {_, depth} = mode) when depth > @deepest or state.types.parts == 0,
    do: not_understood(state, part(type), mode)

  defp read(state, type, %Value{known: {:map_of, known}} = value, mode)
       when elem(mode, 0) != :assume do
    if Form.within?(state.program, known, type),
      do: {true, state},
      else: read_form(state, type, value, mode)
  end

  # Something that was put together here is looked at part by part. Only what is unknown needs the name of its type.
  defp read(state, type, %Value{known: known} = value, {mode, _} = at)
       when known == nil or elem(known, 0) == :list_of do
    named? =
      case Form.of(state.program, type) do
        {:list, element, _} -> mode != :assume and not list_known?(state, element, value, mode)
        _ -> known == nil and Form.named?(state.program, type)
      end

    if named?, do: member(state, type, value, at), else: read_form(state, type, value, at)
  end

  defp read(state, type, value, mode), do: read_form(state, type, value, mode)

  defp list_known?(_, _, %Value{known: {:list_of, {:form, {:made, _, _, _}}}}, :goal), do: true

  defp list_known?(state, element, %Value{known: {:list_of, _}} = value, _) do
    known = Value.type_of_elements(value)
    known != nil and Form.within?(state.program, known, element)
  end

  defp list_known?(_, _, value, _), do: Value.kind(value) not in [nil, :C]

  defp read_form(state, type, value, mode) do
    state = put_types(state, parts: state.types.parts - 1)
    shape(state, {type, Form.of(state.program, type)}, value, mode)
  end

  # -- Types with a name -------------------------------------------------------------------------

  # The condition that a value has a type, by the name of the type. What that says about the parts is added once for each
  # value and each direction, and not for a value inside another one that is being read: `open/2` does that when needed.
  defp member(state, type, value, {mode, _} = at) do
    key = Form.key(state.program, type)
    direction = if mode == :assume, do: :assume, else: :require
    known = Map.get(state.types.members, value.term, %{})
    {condition, state} = has_type(state, key, type, value, direction)
    state = if direction == :require, do: wider(state, known, type, value, condition), else: state
    done = {key, direction, value.term}

    if key in state.types.open or done in state.types.opened do
      {condition, state}
    else
      outer = state.types.open

      {parts, state} =
        state
        |> put_types(open: [key | outer], opened: MapSet.put(state.types.opened, done))
        |> read_form(type, value, put_elem(at, 0, direction))

      fact =
        if direction == :assume,
          do: Term.any([Term.negate(condition), parts]),
          else: Term.any([Term.negate(parts), condition])

      {condition, state |> put_types(open: outer) |> State.fact(fact)}
    end
  end

  # What is assumed is remembered, so that it can be used when the value is taken apart.
  defp has_type(state, key, type, value, direction) do
    {condition, state} = State.apply_unknown(state, {:type, key}, :Bool, [value.term])
    known = Map.get(state.types.members, value.term, %{})

    if direction == :assume and not is_map_key(known, key) do
      members = Map.put(state.types.members, value.term, Map.put(known, key, type))
      {condition, put_types(state, members: members)}
    else
      {condition, state}
    end
  end

  # A value of a narrower type has this one too.
  defp wider(state, known, type, value, condition) do
    for {key, narrow} <- known,
        narrow != type,
        Form.within?(state.program, narrow, type),
        reduce: state do
      state ->
        {has_narrow, state} = State.apply_unknown(state, {:type, key}, :Bool, [value.term])
        State.fact(state, Term.any([Term.negate(has_narrow), condition]))
    end
  end

  defp shape(state, {_, {:union, types}}, value, mode) do
    Enum.reduce_while(types, {false, state}, fn type, {found, state} ->
      case read(state, type, value, deeper(mode, value)) do
        {true, state} -> {:halt, {true, state}}
        {condition, state} -> {:cont, {Term.any([found, condition]), state}}
      end
    end)
  end

  defp shape(state, {_, {:partly, _, wider, _}}, value, {:assume, _} = mode),
    do: read(state, wider, value, deeper(mode, value))

  defp shape(state, {_, {:partly, part, _, narrower}}, value, mode) do
    {_, state} = not_understood(state, part, mode)
    read(state, narrower, value, deeper(mode, value))
  end

  defp shape(state, {_, {:made, _, _, _} = made}, value, {:assume, _}),
    do: Lists.made_element(state, made, value)

  defp shape(state, {_, {:made, _, _, _}}, _, mode),
    do: not_understood(state, {:type, 0, :term, []}, mode)

  defp shape(state, {_, {:literal, literal}}, value, _) do
    {literal, state} = State.literal(state, literal)
    {Value.same(value, literal), state}
  end

  defp shape(state, {_, {:list, element, nonempty?}}, value, {mode, _} = at) do
    empty = if nonempty?, do: false, else: Value.is(:N, value)
    {condition, state} = list(state, element, value, at)

    {name, state} =
      if mode == :assume, do: named_list(state, element, value), else: {true, state}

    {Term.all([name, Term.any([empty, condition])]), state}
  end

  defp shape(state, {_, {:cell, head, tail}}, value, mode) do
    if Value.kind(value) in [nil, :C] do
      {first, rest} = cell(value)
      {parts, state} = elements(state, [{head, first}, {tail, rest}], deeper(mode, value))
      {Term.all([Value.is(:C, value), parts]), state}
    else
      {false, state}
    end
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

  defp shape(state, {type, {:function, _, _} = form}, value, mode),
    do: function(state, {type, form}, value, mode)

  defp shape(state, {_, form}, value, _), do: {simple(form, value), state}

  defp deeper({mode, depth}, %Value{known: nil}), do: {mode, depth + @step_unknown}
  defp deeper({mode, depth}, _), do: {mode, depth + @step_known}

  # The side that is safe for each use.
  defp not_understood(state, _, {:assume, _}), do: {true, state}

  defp not_understood(state, part, _) do
    {false, note_unchecked(state, part)}
  end

  defp note_unchecked(state, part) do
    part = Reader.without_positions(part)

    if part in state.types.unchecked,
      do: state,
      else: put_types(state, unchecked: [part | state.types.unchecked])
  end

  # -- Functions ---------------------------------------------------------------------------------

  # A function type says how many arguments there are, and what comes back for arguments of these types if anything does. As
  # a goal, a function whose code is at hand is read once, for arguments that can be anything of the right types, and for any
  # moment.
  defp function(state, {type, {:function, types, result}}, value, {mode, _} = at) do
    {right?, state} = takes(state, value, types)
    free? = result == nil or Form.of(state.program, result) == :any

    cond do
      mode == :assume or free? or right? == false ->
        {right?, state}

      types != nil and match?({:function, _}, value.known) ->
        {found, impossible, state} = outcome(state, value, types)
        {fits, state} = read(state, result, found.value, deeper(at, value))
        {Term.all([right?, Term.any([impossible, found.raised, fits])]), state}

      true ->
        not_understood(state, part(type), at)
    end
  end

  defp takes(state, value, nil), do: {other?(value, @others.function), state}
  defp takes(state, value, types), do: function?(state, value, length(types))

  # What a function does with some arguments of these types, and the condition that there are none like that.
  defp outcome(state, function, types) do
    {arguments, state} =
      Enum.map_reduce(types, state, fn type, state ->
        {argument, fits, state} = some(state, type)
        {{argument, fits}, state}
      end)

    {values, fits} = Enum.unzip(arguments)
    {value, raised, state} = State.at_any_time(state, &Call.value(&1, function, values))
    {%{value: value, raised: raised}, Term.negate(Term.all(fits)), state}
  end

  @doc """
  What is known to come out of a function without code: the condition that it has a type, the types of the arguments, and that of
  the result, for each type with this many arguments that was ever assumed for it.
  """
  @spec promises(State.t(), Value.t(), arity()) :: [{Term.t(), [Form.typed()], Form.typed()}]
  def promises(state, %Value{term: term}, arity) do
    for {key, type} <- Map.get(state.types.members, term, %{}),
        {:function, types, result} when is_list(types) <- [Form.of(state.program, type)],
        length(types) == arity do
      {condition, _} = State.apply_unknown(state, {:type, key}, :Bool, [term])
      {condition, types, result}
    end
  end

  @doc """
  The condition that a value can stand in for a variable of a law.

  This asks more than the type does. A variable that is a function stands for one that is pure and always returns, see `given/2`.
  """
  @spec stands_for?(State.t(), Form.typed(), Value.t()) :: {Term.t(), State.t()}
  def stands_for?(state, type, value) do
    {fits, _, state} = require(state, type, value)

    case given(Value.new(:N), type) do
      %{known: {:function, {:given, types, _}}} when fits != false ->
        {returns, state} = always_returns(state, value, types)
        {Term.all([fits, returns]), state}

      _ ->
        {fits, state}
    end
  end

  defp always_returns(state, %Value{known: {:either, condition, yes, no}}, types) do
    {yes, state} = always_returns(state, yes, types)
    {no, state} = always_returns(state, no, types)
    {Term.if_then(condition, yes, no), state}
  end

  defp always_returns(state, value, types) do
    if Eval.pure_function?(state, value) do
      {found, impossible, state} = outcome(state, value, types)
      {Term.any([impossible, Term.negate(found.raised)]), state}
    else
      {false, state}
    end
  end

  # -- Types without parts -----------------------------------------------------------------------

  defp simple(:any, _), do: true
  defp simple(:none, _), do: false
  defp simple(:atom, value), do: Value.is(:A, value)
  defp simple(:tuple, value), do: Value.is(:T, value)
  defp simple(:map, value), do: Value.is(:M, value)
  defp simple(form, value) when is_map_key(@others, form), do: other?(value, @others[form])

  defp simple({:integer, low, high}, value) do
    int = Term.field(:i, value.term)
    low = if low, do: {:>=, [int, low]}, else: true
    high = if high, do: {:<=, [int, high]}, else: true
    Term.all([Value.is(:I, value), low, high])
  end

  @doc "The type that says what kind of value this is, as far as that is known."
  @spec kind_of(Value.t()) :: Form.typed()
  def kind_of(%Value{known: {:tuple, values}}),
    do: {:form, {:tuple, Enum.map(values, &kind_of/1)}}

  def kind_of(%Value{known: {:literal, literal}}) when is_float(literal), do: {:form, :float}
  def kind_of(%Value{known: {:list_of, _}}), do: {:form, {:list, {:form, :any}, false}}

  def kind_of(value) do
    any = {:form, :any}

    case {Value.kind(value), boolean?(value)} do
      {:A, true} -> {:form, {:union, [{:form, {:literal, true}}, {:form, {:literal, false}}]}}
      {:I, _} -> {:form, {:integer, nil, nil}}
      {:B, _} -> {:form, {:bits, 0, 8}}
      {kind, _} when kind in [:C, :N] -> {:form, {:list, any, false}}
      {:M, _} -> {:form, :map}
      _ -> any
    end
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

  @doc "The value is a function with this many arguments."
  @spec function?(State.t(), Value.t(), arity()) :: {Term.t(), State.t()}
  def function?(state, %Value{known: {:function, function}}, arity),
    do: {arity_of(function) == arity, state}

  def function?(state, value, arity) do
    case other?(value, @others.function) do
      false ->
        {false, state}

      function? ->
        {arity, state} = State.literal(state, arity)
        {fits, state} = State.apply_unknown(state, :has_arity, :Bool, [value.term, arity.term])
        {Term.all([function?, fits]), state}
    end
  end

  defp arity_of({:fn, clauses, _, _}),
    do: clauses |> Eval.arrows() |> hd() |> elem(1) |> length()

  defp arity_of({:capture, {_, _, _, arity}}), do: arity
  defp arity_of({:absent, {_, _, arity}}), do: arity
  defp arity_of({:given, types, _}), do: length(types)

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

  # `%{optional(any()) => any()}` is every map.
  defp other_fields(state, {type, named, others}, value, mode) do
    any? = fn {key, value} ->
      Form.of(state.program, key) == :any and Form.of(state.program, value) == :any
    end

    if Enum.any?(others, any?),
      do: {true, state},
      else: each_field(state, {type, named, others}, value, mode)
  end

  defp each_field(state, {_, named, others}, %Value{known: {:map, fields}} = value, mode) do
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
  defp each_field(state, {type, named, others}, %Value{known: {:changed, map, fields}}, mode) do
    {written, state} =
      each_field(state, {type, named, others}, %{map | known: {:map, fields}}, mode)

    named =
      Enum.uniq_by(named ++ for({key, _} <- fields, do: {key, nil, :optional}), &elem(&1, 0))

    {rest, state} = each_field(state, {type, named, others}, map, mode)
    {Term.all([written, rest]), state}
  end

  # The names do not matter here: they were looked at one by one.
  defp each_field(state, {type, named, others}, %Value{known: {:map_of, known}}, mode) do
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

  defp each_field(state, {type, _, _}, _, mode), do: not_understood(state, part(type), mode)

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

  defp cell(%Value{known: {:cons, head, tail}}), do: {head, tail}

  defp cell(value),
    do: {Value.new(Term.field(:hd, value.term)), Value.new(Term.field(:tl, value.term))}

  # As an assumption, the type is said of the first two elements. The rest is remembered in the value and by the name of
  # the type, and said when a pattern takes the list apart.
  defp list(state, element, value, {:assume, depth} = mode) do
    {head, tail} = cell(value)

    {first, state} = read(state, element, head, deeper(mode, value))

    {rest, state} =
      if depth < 2 * @step_unknown,
        do:
          read(
            state,
            {:form, {:list, element, false}},
            tail,
            {:assume, depth + 2 * @step_unknown}
          ),
        else: named_list(state, element, tail)

    {Term.all([Value.is(:C, value), first, rest]), state}
  end

  # As a goal, the list is known to its end, or known as a list of this very type, or it has the type by its name.
  defp list(state, element, value, mode) do
    case value.known do
      {:cons, head, tail} ->
        {first, state} = read(state, element, head, deeper(mode, value))
        {rest, state} = read(state, {:form, {:list, element, false}}, tail, mode)
        {Term.all([first, rest]), state}

      {:literal, _} ->
        {false, state}

      {:list_of, {:form, {:made, :joined, collection, function}}} when elem(mode, 0) == :goal ->
        {item, possible, state} = Lists.some_element(state, collection)
        {made, raised, state} = Call.aside(state, function, [item])
        {fits, state} = read(state, {:form, {:list, element, false}}, made, deeper(mode, value))
        {Term.all([Value.is(:C, value), Term.any([Term.negate(possible), raised, fits])]), state}

      {:list_of, _} ->
        elements(state, element, value, mode)

      _ ->
        if Value.kind(value) in [nil, :C],
          do: list_parts(state, element, value, mode),
          else: {false, state}
    end
  end

  defp elements(state, element, value, mode) do
    known = Value.type_of_elements(value)

    cond do
      known && Form.within?(state.program, known, element) -> {Value.is(:C, value), state}
      elem(mode, 0) == :goal -> each_element(state, element, value, mode)
      true -> list_parts(state, element, value, mode)
    end
  end

  # An element of the list that would be wrong gets a name. If there is none, all of them fit.
  defp each_element(state, element, value, mode) do
    {item, possible, state} = Lists.some_element(state, value)
    {fits, state} = read(state, element, item, deeper(mode, value))
    {Term.all([Value.is(:C, value), Term.any([Term.negate(possible), fits])]), state}
  end

  # This is what `member/4` says about a list. If the answer stays open, the type of the list is what was missing.
  defp list_parts(state, element, value, mode) do
    state = note_unchecked(state, part({:form, {:list, element, false}}))
    head = Value.new(Term.field(:hd, value.term))
    tail = Value.new(Term.field(:tl, value.term))
    {first, state} = read(state, element, head, deeper(mode, value))
    {rest, state} = read(state, {:form, {:list, element, false}}, tail, mode)
    {Term.all([Value.is(:C, value), first, rest]), state}
  end

  # What was put together here needs no name, because all of its parts are looked at.
  defp named_list(state, element, value) do
    if Value.kind(value) == nil do
      type = {:form, {:list, element, false}}
      has_type(state, Form.key(state.program, type), type, value, :assume)
    else
      {Term.any([Value.is(:N, value), Value.is(:C, value)]), state}
    end
  end

  # What a message shows for a type.
  defp part(type), do: Form.written(type)
end
