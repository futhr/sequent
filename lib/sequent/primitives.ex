defmodule Sequent.Primitives do
  @moduledoc """
  Models of functions that have no Elixir code: those of the VM and of Erlang's library.

  Each model says for every kind of argument what the real function does, or leaves it unknown. Integers are exact.
  Floats are not opened: the same operation on the same values gives the same answer.

  A model belongs to one module, name and arity. `call/3` gives `nil` when there is none.

  A test runs every model against the real function.
  """

  alias Sequent.Eval
  alias Sequent.Eval.Call
  alias Sequent.Primitives.Lists
  alias Sequent.Primitives.Maps
  alias Sequent.Primitives.Neutral
  alias Sequent.Primitives.Patterns
  alias Sequent.Primitives.Products
  alias Sequent.Primitives.Ranges
  alias Sequent.Primitives.Sets
  alias Sequent.State
  alias Sequent.Term
  alias Sequent.Types
  alias Sequent.Value

  @comparisons [:<, :>, :>=, :"=<"]
  @kinds %{is_integer: :I, is_atom: :A, is_binary: :B, is_tuple: :T, is_map: :M}
  @others %{is_float: 0, is_pid: 1, is_function: 2, is_reference: 3, is_port: 4}

  # Conversions: the kind of the argument that always works, and the kind of the result.
  # Tuples up to this size are compared element by element when a program asks for their size.
  @small_tuple 6

  @conversions %{
    integer_to_binary: {:I, :B},
    integer_to_list: {:I, :list},
    atom_to_binary: {:A, :B},
    atom_to_list: {:A, :list},
    float_to_binary: {:float, :B},
    float_to_list: {:float, :list},
    tuple_to_list: {:T, :list},
    binary_to_integer: {nil, :I},
    binary_to_float: {nil, :float},
    binary_to_list: {:B, :list},
    binary_to_atom: {nil, :A},
    list_to_atom: {nil, :A},
    list_to_binary: {nil, :B},
    list_to_float: {nil, :float},
    list_to_integer: {nil, :I},
    list_to_tuple: {nil, :T},
    iolist_to_binary: {:B, :B},
    term_to_binary: {:any, :B},
    md5: {nil, :B},
    phash2: {:any, :I}
  }

  @doc "What the function gives for these arguments, or `nil` when there is no model."
  @spec call(State.t(), mfa(), [Value.t()]) :: Eval.result() | nil
  def call(state, {:erlang, name, arity}, arguments), do: erlang(state, name, arity, arguments)

  def call(state, {module, name, arity}, arguments) when module in [:maps, Access] do
    Maps.call(state, {module, name, arity}, arguments)
  end

  def call(state, {module, name, arity}, arguments) when module in [:lists, Enum] do
    Lists.call(state, {module, name, arity}, arguments)
  end

  def call(state, {module, _, _} = function, arguments) when module in [:sets, MapSet],
    do: Sets.call(state, function, arguments)

  def call(state, {Range, :new, 2}, [first, last]), do: Ranges.new(state, first, last)
  def call(state, {:re, :import, 1}, [exported]), do: Patterns.import(state, exported)
  def call(state, {String.Chars, :to_string, 1}, [value]), do: to_string(state, value)
  def call(_, _, _), do: nil

  # `apply(Module, :name, [a, b])` is an ordinary call when all of this is known.
  defp erlang(state, :apply, 3, [module, name, list]) do
    with {:literal, name} when is_atom(name) <- name.known,
         arguments when arguments != nil <- Value.elements(list),
         do: Call.on_module(state, module, name, arguments),
         else: (_ -> nil)
  end

  defp erlang(state, :apply, 2, [function, list]) do
    with arguments when arguments != nil <- Value.elements(list),
         do: Call.value(state, function, arguments)
  end

  # -- Arithmetic --------------------------------------------------------------------------------

  defp erlang(state, name, 2, [x, y]) when name in [:+, :-, :*] do
    integers = Term.all([Value.is(:I, x), Value.is(:I, y)])
    exact = {:I, [{name, [int(x), int(y)]}]}
    state = if name == :*, do: Products.multiplied(state, int(x), int(y)), else: state

    if integers == true do
      named(state, exact)
    else
      # Adding and multiplying floats does not depend on the order.
      operands = if name == :-, do: [x, y], else: Enum.sort_by([x, y], & &1.term)
      {other, fails, state} = State.answer(state, {:float, name}, operands)
      numbers = Term.all([number?(x), number?(y)])
      raises = Term.all([Term.negate(integers), Term.any([Term.negate(numbers), fails])])
      state = State.fact(state, Term.any([fails, Types.other?(other, 0)]))
      {other, state} = Neutral.sum(state, name, {x, y}, other.term, fails)
      {value, state} = named(state, Term.if_then(integers, exact, other))
      {value, State.raise_if(state, raises, {:arithmetic, name})}
    end
  end

  defp erlang(state, name, 2, [x, y]) when name in [:band, :bor] do
    case mask(name, int(x), int(y)) do
      nil ->
        nil

      result ->
        integers = Term.all([Value.is(:I, x), Value.is(:I, y)])
        {value, state} = named(state, {:I, [result]})
        {value, State.raise_if(state, Term.negate(integers), {:arithmetic, name})}
    end
  end

  defp erlang(state, name, 2, [x, y]) when name in [:div, :rem] do
    quotient = {:quot, [int(x), int(y)]}
    result = if name == :div, do: quotient, else: {:-, [int(x), {:*, [int(y), quotient]}]}
    fits = Term.all([Value.is(:I, x), Value.is(:I, y), Term.negate(Term.equal(int(y), 0))])
    state = Products.divided(state, int(y))
    {dropped, state} = if name == :div, do: Neutral.division(state, x, y), else: {false, state}
    {value, state} = named(state, Term.if_then(dropped, x.term, {:I, [result]}))
    wrong = Term.negate(Term.any([fits, dropped]))
    {value, State.raise_if(state, wrong, {:arithmetic, name})}
  end

  defp erlang(state, name, 1, [x]) when name in [:-, :+, :abs] do
    result =
      case name do
        :- -> {:-, [int(x)]}
        :+ -> int(x)
        :abs -> {:abs, [int(x)]}
      end

    of_number(state, name, x, {:I, [result]}, 0)
  end

  defp erlang(state, name, 1, [x]) when name in [:round, :trunc, :floor, :ceil] do
    of_number(state, name, x, {:I, [int(x)]}, :I)
  end

  defp erlang(state, :/, 2, [x, y]) do
    {value, fails, state} = State.answer(state, {:float, :/}, [x, y])
    state = State.fact(state, Term.any([fails, Types.other?(value, 0)]))
    numbers = Term.all([number?(x), number?(y)])
    {value, State.raise_if(state, Term.any([Term.negate(numbers), fails]), {:arithmetic, :/})}
  end

  # -- Comparing ---------------------------------------------------------------------------------

  defp erlang(state, name, 2, [x, y]) when name in @comparisons do
    condition =
      case name do
        :< -> less(x, y)
        :> -> less(y, x)
        :>= -> Term.negate(less(x, y))
        :"=<" -> Term.negate(less(y, x))
      end

    State.boolean(state, condition)
  end

  # Of two values that compare as equal, the first is taken.
  defp erlang(state, :max, 2, [x, y]), do: State.choose(state, less(x, y), y, x)
  defp erlang(state, :min, 2, [x, y]), do: State.choose(state, less(y, x), y, x)

  defp erlang(state, name, 2, [x, y]) when name in [:"=:=", :"=/=", :==, :"/="] do
    state = state |> State.note_map(x) |> State.note_map(y) |> State.note_same(x, y)
    same = if name in [:"=:=", :"=/="], do: Value.same(x, y), else: loosely_same(x, y)
    State.boolean(state, if(name in [:"=:=", :==], do: same, else: Term.negate(same)))
  end

  # -- Booleans ----------------------------------------------------------------------------------

  defp erlang(state, :not, 1, [x]) do
    {no, state} = State.literal(state, false)
    {value, state} = State.boolean(state, Value.same(x, no))
    {value, State.raise_if(state, Term.negate(Types.boolean?(x)), :not_a_boolean)}
  end

  defp erlang(state, name, 2, [x, y]) when name in [:and, :or, :xor] do
    {yes, state} = State.literal(state, true)
    {x_holds, y_holds} = {Value.same(x, yes), Value.same(y, yes)}

    condition =
      case name do
        :and -> Term.all([x_holds, y_holds])
        :or -> Term.any([x_holds, y_holds])
        :xor -> Term.negate(Term.equal(x_holds, y_holds))
      end

    {value, state} = State.boolean(state, condition)
    booleans = Term.all([Types.boolean?(x), Types.boolean?(y)])
    {value, State.raise_if(state, Term.negate(booleans), :not_a_boolean)}
  end

  # -- Type tests --------------------------------------------------------------------------------

  defp erlang(state, name, 1, [x]) when is_map_key(@kinds, name) do
    State.boolean(state, Value.is(@kinds[name], x))
  end

  defp erlang(state, name, 1, [x]) when is_map_key(@others, name) do
    State.boolean(state, Types.other?(x, @others[name]))
  end

  defp erlang(state, :is_list, 1, [x]), do: State.boolean(state, list?(x))
  defp erlang(state, :is_boolean, 1, [x]), do: State.boolean(state, Types.boolean?(x))
  defp erlang(state, :is_number, 1, [x]), do: State.boolean(state, number?(x))

  defp erlang(state, :is_bitstring, 1, [x]) do
    State.boolean(state, Term.any([Value.is(:B, x), Types.other?(x, 5)]))
  end

  defp erlang(state, :is_function, 2, [x, arity]) do
    case arity.known do
      {:literal, arity} when is_integer(arity) and arity >= 0 ->
        {fits, state} = Types.function?(state, x, arity)
        State.boolean(state, fits)

      _ ->
        {fits, state} = State.apply_unknown(state, :has_arity, :Bool, [x.term, arity.term])
        {value, state} = State.boolean(state, Term.all([Types.other?(x, 2), fits]))
        wrong = Term.negate(Term.all([Value.is(:I, arity), {:>=, [int(arity), 0]}]))
        {value, State.raise_if(state, wrong, {:bad_argument, {:erlang, :is_function, 2}})}
    end
  end

  # -- Lists and tuples --------------------------------------------------------------------------

  defp erlang(state, name, 1, [x]) when name in [:hd, :tl] do
    {head, tail, state} = Sequent.Eval.Pattern.take_apart(state, x)
    value = if name == :hd, do: head, else: tail
    {value, State.raise_if(state, Term.negate(Value.is(:C, x)), :empty_list)}
  end

  defp erlang(state, :length, 1, [x]), do: Lists.length(state, x)

  defp erlang(state, :++, 2, [x, y]) do
    case Value.elements(x) do
      nil -> nil
      elements -> State.list(state, elements, y)
    end
  end

  defp erlang(state, :element, 2, [%Value{known: {:literal, index}}, tuple])
       when index in 1..32 do
    case tuple.known do
      {:tuple, values} when index <= length(values) ->
        {Enum.at(values, index - 1), state}

      {:tuple, _} ->
        never(state, {:bad_argument, {:erlang, :element, 2}})

      _ ->
        {conditions, elements} =
          Enum.map_reduce(1..index//1, Term.field(:ts, tuple.term), fn
            ^index, elements -> {Term.is(:TC, elements), elements}
            _, elements -> {Term.is(:TC, elements), Term.field(:tt, elements)}
          end)

        fits = Term.all([Value.is(:T, tuple) | conditions])
        state = State.raise_if(state, Term.negate(fits), {:bad_argument, {:erlang, :element, 2}})
        {Value.new(Term.field(:th, elements)), state}
    end
  end

  defp erlang(state, :setelement, 3, [
         %Value{known: {:literal, index}},
         %Value{known: {:tuple, values}},
         value
       ])
       when is_integer(index) do
    if index in 1..length(values)//1,
      do: State.tuple(state, List.replace_at(values, index - 1, value)),
      else: never(state, {:bad_argument, {:erlang, :setelement, 3}})
  end

  defp erlang(state, :tuple_size, 1, [%Value{known: {:tuple, values}}]),
    do: State.literal(state, length(values))

  # The size of a small tuple says how many elements there are, and the other way round.
  defp erlang(state, :tuple_size, 1, [x]) do
    {size, state} = size(state, :tuple_size, x, Value.is(:T, x))

    state =
      Enum.reduce(0..@small_tuple, state, fn n, state ->
        shape = Types.tuple_parts(x, n).condition
        same = Term.equal(Term.equal(int(size), n), shape)
        State.fact(state, Term.any([Term.negate(Value.is(:T, x)), same]))
      end)

    {size, state}
  end

  defp erlang(state, :map_size, 1, [%Value{known: {:map, fields}}]),
    do: State.literal(state, map_size(fields))

  defp erlang(state, :map_size, 1, [x]), do: size(state, :map_size, x, Value.is(:M, x))

  defp erlang(state, :byte_size, 1, [x]) do
    length = {:blen, [Term.field(:b, x.term)]}
    state = State.fact(state, {:>=, [length, 0]})

    if Value.is(:B, x) == true do
      named(state, {:I, [length]})
    else
      {odd, state} = State.apply_unknown(state, :size_in_bytes, :Int, [x.term])
      state = State.fact(state, {:>=, [odd, 1]})
      {value, state} = named(state, {:I, [Term.if_then(Value.is(:B, x), length, odd)]})
      bits = Term.any([Value.is(:B, x), Types.other?(x, 5)])
      {value, State.raise_if(state, Term.negate(bits), {:bad_argument, {:erlang, :byte_size, 1}})}
    end
  end

  defp erlang(state, name, 2, [key, map]) when name in [:is_map_key, :map_get] do
    Maps.call(state, {:maps, if(name == :map_get, do: :get, else: :is_key), 2}, [key, map])
  end

  # -- Conversions -------------------------------------------------------------------------------

  defp erlang(state, name, arity, [x | rest] = arguments)
       when is_map_key(@conversions, name) and arity in [1, 2] do
    {from, to} = @conversions[name]
    {value, fails, state} = State.answer(state, {:erlang, name, arity}, arguments)
    # With options, or with a base, even the right kind of argument can be refused.
    safe = if rest == [], do: kind(from, x), else: false
    fine = Term.any([safe, Term.negate(fails)])
    state = State.fact(state, Term.any([Term.negate(fine), kind(to, value)]))

    {value,
     State.raise_if(
       state,
       Term.all([Term.negate(safe), fails]),
       {:bad_argument, {:erlang, name, arity}}
     )}
  end

  # -- Not returning -----------------------------------------------------------------------------

  defp erlang(state, name, _, [reason | _]) when name in [:error, :nif_error],
    do: never(state, {:raise, reason})

  defp erlang(state, name, 1, [value]) when name in [:throw, :exit],
    do: never(state, {name, value})

  # With a kind or a stack trace that it does not know, this function returns `:badarg`.
  defp erlang(state, :raise, 3, [kind, reason, stacktrace] = arguments) do
    case {kind.known, stacktrace.known in [:stacktrace, {:literal, []}]} do
      {{:literal, :error}, true} ->
        never(state, {:raise, reason})

      {{:literal, kind}, true} when kind in [:throw, :exit] ->
        never(state, {kind, reason})

      _ ->
        terms = Enum.map(arguments, & &1.term)
        {raises, state} = State.apply_unknown(state, {:raises, :raise}, :Bool, terms)
        {value, state} = State.literal(state, :badarg)
        {value, State.raise_if(state, raises, {:unknown, :raise})}
    end
  end

  defp erlang(_, _, _, _), do: nil

  # -- Parts -------------------------------------------------------------------------------------

  defp mask(_, x, x), do: x
  defp mask(:band, _, 0), do: 0
  defp mask(:band, x, -1), do: x
  defp mask(:band, x, 1), do: low_bit(x)
  defp mask(:bor, x, 0), do: x
  defp mask(:bor, _, -1), do: -1
  defp mask(:bor, x, 1), do: {:-, [{:+, [x, 1]}, low_bit(x)]}
  defp mask(name, x, y) when x in [-1, 0, 1], do: mask(name, y, x)
  defp mask(_, _, _), do: nil

  # Division truncates towards zero. An odd negative has remainder -1 and low bit 1.
  defp low_bit(x), do: {:abs, [{:-, [x, {:*, [2, {:quot, [x, 2]}]}]}]}

  defp named(state, term), do: State.name_value(state, Value.new(term))
  defp never(state, reason), do: {State.nothing(), State.raise_if(state, true, reason)}
  defp int(value), do: Term.field(:i, value.term)

  @doc "The value is a list, proper or not."
  @spec list?(Value.t()) :: Term.t()
  def list?(value), do: Term.any([Value.is(:N, value), Value.is(:C, value)])

  @doc "The value is an integer or a float."
  @spec number?(Value.t()) :: Term.t()
  def number?(value), do: Term.any([Value.is(:I, value), Types.other?(value, 0)])

  defp kind(nil, _), do: false
  defp kind(:any, _), do: true
  defp kind(:list, value), do: list?(value)
  defp kind(:float, value), do: Types.other?(value, 0)
  defp kind(kind, value), do: Value.is(kind, value)

  # An operation that is exact for an integer. For a float it is not opened, but its kind is known.
  defp of_number(state, name, x, exact, float_result) do
    if Value.is(:I, x) == true do
      named(state, exact)
    else
      {other, state} = State.apply_unknown(state, {:float, name}, :V, [x.term])
      other = Value.new(other)
      kind = if float_result == :I, do: Value.is(:I, other), else: Types.other?(other, 0)
      state = State.fact(state, kind)
      {value, state} = named(state, Term.if_then(Value.is(:I, x), exact, other.term))
      {value, State.raise_if(state, Term.negate(number?(x)), {:arithmetic, name})}
    end
  end

  defp size(state, name, x, fits) do
    {size, state} = State.apply_unknown(state, name, :Int, [x.term])

    state =
      state
      |> State.fact({:>=, [size, 0]})
      |> State.raise_if(Term.negate(fits), {:bad_argument, {:erlang, name, 1}})

    named(state, {:I, [size]})
  end

  # Known for two integers. Otherwise only that the same question has the same answer, and that nothing is
  # smaller than itself.
  defp less(x, y) do
    cond do
      x.term == y.term -> false
      Value.is(:I, x) == true and Value.is(:I, y) == true -> {:<, [int(x), int(y)]}
      true -> {:less, [x.term, y.term]}
    end
  end

  @doc """
  The values are equal with `==`.

  `==` and `===` differ only on numbers. So with a value that has no number in it they are the same.
  """
  @spec loosely_same(Value.t(), Value.t()) :: Term.t()
  def loosely_same(x, y) do
    same = Value.same(x, y)

    cond do
      same == true -> true
      Value.other_keys?(x, y) -> false
      Value.is(:I, x) == true and Value.is(:I, y) == true -> same
      no_number?(x) or no_number?(y) -> same
      # The order does not matter, and so both ways are the same question.
      true -> {:loose, Enum.sort([x.term, y.term])}
    end
  end

  defp no_number?(%Value{known: known}) do
    case known do
      {:literal, literal} -> not is_number(literal)
      {kind, _} when kind in [:boolean, :text] -> true
      {:cons, head, tail} -> no_number?(head) and no_number?(tail)
      {:tuple, values} -> Enum.all?(values, &no_number?/1)
      {:map, fields} -> fields |> Map.values() |> Enum.all?(&no_number?/1)
      _ -> false
    end
  end

  # What a string interpolation does with a value that is not a binary.
  defp to_string(state, x) do
    if Value.kind(x) == :B do
      {x, state}
    else
      {number, state} = State.apply_unknown(state, :to_string, :Int, [x.term])
      {fails, state} = State.apply_unknown(state, :to_string_fails, :Bool, [x.term])

      safe =
        Term.any([
          Value.is(:B, x),
          Value.is(:I, x),
          Value.is(:A, x),
          Value.is(:N, x),
          Types.other?(x, 0)
        ])

      {value, state} = named(state, Term.if_then(Value.is(:B, x), x.term, {:B, [number]}))
      state = State.note_unknown(state, {:call, {String.Chars, :to_string, 1}})

      {value,
       State.raise_if(
         state,
         Term.all([Term.negate(safe), fails]),
         {:unknown_call, {String.Chars, :to_string, 1}}
       )}
    end
  end
end
