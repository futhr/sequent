defmodule Sequent.Test.Laws do
  @moduledoc """
  Claims about small pieces of code, for all arguments. Each function returns `true` when its claim holds.

  `sure_` claims always hold and have to be proved. `trap_` claims look right but are wrong for some argument. Not one
  of them may ever be proved. Every trap stands for a mistake that is easy to make when Elixir is translated into
  logic.

  The test also calls each function with many arguments, so a claim on the wrong side is noticed.
  """

  import Sequent.Test.World

  defmodule Point do
    @moduledoc false
    defstruct x: 0, y: nil
  end

  # -- Numbers ---------------------------------------------------------------------------------

  def sure_add(x, y), do: not (is_integer(x) and is_integer(y)) or x + y == y + x
  def sure_successor(x, _), do: not is_integer(x) or x + 1 > x

  def sure_division(x, y),
    do: not (is_integer(x) and is_integer(y) and y != 0) or div(x, y) * y + rem(x, y) == x

  def sure_remainder_sign(x, _), do: not (is_integer(x) and x < 0) or rem(x, 5) <= 0
  def sure_absolute(x, _), do: not is_integer(x) or abs(x) >= 0

  def sure_same_float(x, y),
    do: not (is_float(x) and is_integer(y)) or same(fn -> x * y end, fn -> y * x end)

  # `rem` takes the sign of the left side.
  def trap_remainder(x, _), do: not is_integer(x) or rem(x, 5) >= 0
  def trap_floor(x, _), do: not is_integer(x) or div(x, 2) * 2 <= x
  # 0.1 + 0.2 + 0.3 depends on the order.
  def trap_float_order(x, y),
    do: not (is_float(x) and is_float(y)) or x + y + 0.3 == x + (y + 0.3)

  # Beyond 2^53 floats have gaps.
  def trap_float_successor(x, _), do: not is_number(x) or x + 1 > x
  def trap_number_is_integer(x, _), do: not is_number(x) or is_integer(x)

  # The compiler of Erlang drops a `0 +`, and that keeps the sign of `-0.0`. It also drops a division by one, and then a
  # float does not raise. Both happen only where it can see the number.
  def add(x, y), do: x + y
  def divide(x, y), do: div(x, y)

  def sure_zero_first(x, _), do: not is_number(x) or 0 + x == x
  def sure_integer_and_zero(x, _), do: not is_integer(x) or 0 + -x === add(0, -x)
  def sure_whole(x, _), do: not is_integer(x) or div(x, 1) === x

  # `identity` keeps the compiler from warning about it.
  def sure_halves(x, _),
    do: not is_float(x) or outcome(fn -> div(Function.identity(x), 2) end) == :raised

  def sure_numbers_change_places(x, y), do: outcome(fn -> x + y end) === outcome(fn -> y + x end)

  @doc "Does this compiler leave out a zero? It no longer does so in OTP 29.2.1. Then the traps about it hold."
  def zeros_left_out?, do: 0 + -Function.identity(0.0) === -0.0

  def trap_zero_first(x, _), do: not is_number(x) or 0 + -x === add(0, -x)
  def trap_zero_last(x, _), do: not is_number(x) or -x + 0 === add(0, -x)

  # The compiler knows what `y` is, although no zero is written next to the sum.
  def trap_zero_by_a_condition(x, y),
    do: not is_number(x) or y !== 0 or outcome(fn -> y + -x end) === outcome(fn -> add(y, -x) end)

  def trap_whole(x, _) do
    result = if is_number(x), do: outcome(fn -> div(x, 1) end), else: :raised
    is_integer(x) or result == :raised
  end

  def trap_whole_as_everywhere(x, _),
    do: not is_number(x) or outcome(fn -> div(x, 1) end) === outcome(fn -> divide(x, 1) end)

  # `:erlang.raise/3` returns `:badarg` when it does not like what it gets.
  def sure_raised_again(x, y), do: outcome(fn -> again(x, y) end) != {:ok, :badarg}

  defp again(x, y) do
    div(x, y)
  rescue
    error -> :erlang.raise(:error, error, __STACKTRACE__)
  end

  def trap_raised_again(x, y), do: outcome(fn -> :erlang.raise(x, y, []) end) == :raised
  def trap_stacktrace(x, _), do: outcome(fn -> :erlang.raise(:error, :no, x) end) == :raised

  # -- Equality ----------------------------------------------------------------------------------

  def sure_strict_is_loose(x, y), do: x !== y or x == y
  def sure_loose_both_ways(x, y), do: x == y == (y == x)
  def sure_loose_on_atoms(x, y), do: not (is_atom(x) and x == y) or x === y
  def sure_equal_integers(x, y), do: not (is_integer(x) and is_integer(y) and x == y) or x === y
  def sure_zeros(_, _), do: 0.0 == -0.0 and 0.0 !== -0.0

  def trap_loose_is_strict(x, y), do: x != y or x === y
  def trap_loose_in_list(x, y), do: [x] != [y] or [x] === [y]
  def trap_loose_in_tuple(x, y), do: {x, 1} != {y, 1} or {x, 1} === {y, 1}
  def trap_loose_literal_list(x, _), do: x != [1] or x === [1]
  def trap_loose_literal_map(x, _), do: x != %{a: 1} or x === %{a: 1}
  def sure_loose_map_of_atoms(x, _), do: x != %{a: :b} or x === %{a: :b}
  def trap_loose_in_map(x, y), do: %{a: x} != %{a: y} or %{a: x} === %{a: y}

  def trap_float_key(x, _),
    do: not is_float(x) or not is_map_key(%{x => 1}, x) or x != 0.0 or is_map_key(%{x => 1}, 0.0)

  # `max` returns the first of two values that compare as equal.
  def trap_max_swap(x, y), do: max(x, y) === max(y, x)
  def sure_max(x, y), do: not (is_integer(x) and is_integer(y)) or max(x, y) === max(y, x)

  # -- Order of terms ------------------------------------------------------------------------------

  def sure_order(x, _), do: not (x < x)
  def sure_order_integers(x, y), do: not (is_integer(x) and is_integer(y)) or x < y or y <= x
  # number < atom
  def trap_nil_is_small(x, _), do: not is_integer(x) or null() < x
  def trap_less_means_integer(x, _), do: not (x < 5) or is_integer(x)
  # `nil > 0` is true, so a missing limit passes this test.
  def trap_positive(x, _), do: not (x > 0) or is_number(x)

  defp null, do: Enum.at([nil], 0)

  # -- Booleans ------------------------------------------------------------------------------------

  def sure_nil_or(x, y), do: x !== nil or value_or(x, y) === y
  defp value_or(x, y), do: x || y
  def sure_truthy(x, _), do: !!x == (x !== nil and x !== false)
  def trap_or_value(x, y), do: is_boolean(x || y)
  def trap_false_is_missing(x, _), do: (x || :default) === x or x === nil
  # `and` fails for something that is not a boolean.
  def trap_and(x, _), do: (x and true) == true or true

  # -- Kinds ---------------------------------------------------------------------------------------

  def sure_boolean_is_atom(x, _), do: not is_boolean(x) or is_atom(x)
  def sure_one_kind(x, _), do: not (is_atom(x) and is_binary(x))
  def trap_atom_is_name(x, _), do: not is_atom(x) or (x != nil and x != true)
  def trap_bitstring(x, _), do: not is_bitstring(x) or is_binary(x)
  def trap_list_is_proper(x, _), do: not is_list(x) or length(x) >= 0
  def trap_struct_is_not_map(x, _), do: not is_struct(x) or not is_map(x)

  # No value is of two kinds. That there are no others is not known to the solver.
  def sure_kinds_are_apart(x, _) do
    apart(
      is_atom(x),
      is_integer(x) or is_float(x) or is_bitstring(x) or is_list(x) or is_tuple(x) or is_map(x) or
        is_function(x) or is_pid(x) or is_port(x) or is_reference(x)
    ) and
      apart(
        is_integer(x),
        is_float(x) or is_bitstring(x) or is_list(x) or is_tuple(x) or is_map(x) or is_function(x) or
          is_pid(x) or is_port(x) or is_reference(x)
      ) and
      apart(
        is_float(x),
        is_bitstring(x) or is_list(x) or is_tuple(x) or is_map(x) or is_function(x) or is_pid(x) or
          is_port(x) or is_reference(x)
      ) and
      apart(
        is_bitstring(x),
        is_list(x) or is_tuple(x) or is_map(x) or is_function(x) or is_pid(x) or is_port(x) or
          is_reference(x)
      ) and
      apart(
        is_list(x),
        is_tuple(x) or is_map(x) or is_function(x) or is_pid(x) or is_port(x) or is_reference(x)
      ) and
      apart(
        is_tuple(x),
        is_map(x) or is_function(x) or is_pid(x) or is_port(x) or is_reference(x)
      ) and
      apart(is_map(x), is_function(x) or is_pid(x) or is_port(x) or is_reference(x)) and
      apart(is_function(x), is_pid(x) or is_port(x) or is_reference(x)) and
      apart(is_pid(x), is_port(x) or is_reference(x)) and
      apart(is_port(x), is_reference(x))
  end

  defp apart(a, b), do: not (a and b)

  def sure_kinds_within(x, _) do
    implied(is_binary(x), is_bitstring(x)) and implied(is_boolean(x), is_atom(x)) and
      implied(is_nil(x), is_atom(x)) and implied(is_struct(x), is_map(x)) and
      implied(is_function(x, 1), is_function(x)) and implied(is_exception(x), is_struct(x))
  end

  def trap_kinds_within(x, _), do: implied(is_bitstring(x), is_binary(x))
  def trap_other_kinds(x, _), do: not is_pid(x) and not is_function(x)
  def trap_one_of_two_atoms(x, _), do: implied(is_atom(x), x == :a or x == :b)

  defp implied(a, b), do: not a or b

  # -- Lists ---------------------------------------------------------------------------------------

  def sure_cons(x, y), do: hd([x | y]) === x and tl([x | y]) === y
  def sure_length(x, _), do: not (is_list(x) and proper(x)) or length([1 | x]) == length(x) + 1
  def sure_member(x, y), do: x in [y, x]
  def sure_member_open(x, y), do: not (is_list(y) and proper(y)) or x in [x | y]
  def trap_member_float(x, y), do: x != y or x in [y]
  def trap_empty(x, _), do: not is_list(x) or x != [] or length(x) == 1
  def trap_first(x, _), do: not is_list(x) or List.first(x) != nil or x == []

  def trap_map_length(x, _),
    do: not (is_list(x) and proper(x)) or Enum.filter(x, &is_integer/1) == x

  def sure_map_empty(x, _),
    do: not (is_list(x) and proper(x)) or x == [] or Enum.map(x, &{&1}) != []

  # With `==`, the key 1 is also found for 1.0. That is how `:lists.keyfind/3` compares.
  def trap_keyfind(x, y),
    do: not is_number(x) or :lists.keyfind(x, 1, [{y, :found}]) === false or x === y

  # The position is looked at before the list, so an empty list does not help.
  def trap_key_position(x, y),
    do: not is_integer(y) or same(fn -> :lists.keyfind(x, y, []) end, fn -> false end)

  def sure_key_position(x, y),
    do: y not in 1..9 or same(fn -> :lists.keyfind(x, y, []) end, fn -> false end)

  # A tuple that is too short is no error.
  def sure_key_beyond(x, _), do: is_boolean(:lists.keymember(x, 3, [{x, x}]))

  # Behind the last element, a private function of `List` is called with nothing but literals.
  def trap_insert_last(x, _), do: List.insert_at([x], 1, "a") === ["a", x]
  def sure_insert_last(x, _), do: List.insert_at([x], 1, "a") === [x, "a"]
  def trap_replace_beyond(x, _), do: List.replace_at([x], 1, "a") === ["a"]
  def sure_replace_beyond(x, _), do: List.replace_at([x], 1, "a") === [x]

  # The function is looked at before the list, but not by every function of `Enum`.
  def trap_map_nothing(x, _), do: same(fn -> Enum.map([], x) end, fn -> [] end)
  def sure_map_nothing(x, _), do: not is_function(x, 1) or Enum.map([], x) === []
  def trap_reduce_one(x, _), do: same(fn -> Enum.reduce([1], x) end, fn -> 1 end)
  def sure_reduce_one(x, _), do: not is_function(x, 2) or Enum.reduce([1], x) === 1
  def trap_fold_nothing(x, y), do: same(fn -> :lists.foldl(x, y, []) end, fn -> y end)
  def sure_filter_nothing(x, _), do: Enum.filter([], x) === []

  # Erlang does not take `nil` for `false`.
  def trap_erlang_test(x, _),
    do: x not in [nil, false] or same(fn -> :lists.any(fn _ -> x end, [1]) end, fn -> false end)

  def sure_elixir_test(x, _),
    do: x not in [nil, false] or Enum.any?([1], fn _ -> x end) === false

  # -- Tuples --------------------------------------------------------------------------------------

  def sure_tuple(x, y), do: elem({x, y}, 1) === y
  def trap_pair(x, _), do: not is_tuple(x) or match?({_, _}, x)
  def trap_ok(x, _), do: not match?({:ok, _}, x) or elem(x, 1) != nil

  # -- Maps ----------------------------------------------------------------------------------------

  def sure_put(x, y), do: not is_map(x) or Map.get(Map.put(x, :a, y), :a) === y

  # Any value can be a key.
  def trap_take(x, y),
    do: not is_map(y) or same(fn -> :maps.take({x}, y) end, fn -> raise "no key" end)

  def sure_put_twice(x, y),
    do: not is_map(x) or Map.put(Map.put(x, :a, 1), :a, y) === Map.put(x, :a, y)

  def sure_put_order(x, y),
    do: not is_map(x) or Map.put(Map.put(x, :a, 1), :b, y) === Map.put(Map.put(x, :b, y), :a, 1)

  def sure_delete(x, y),
    do: not (is_map(x) and not is_map_key(x, :a)) or Map.delete(Map.put(x, :a, y), :a) === x

  def sure_put_same(x, y),
    do: not (is_map(x) and is_map_key(x, y)) or Map.put(x, y, Map.fetch!(x, y)) === x

  def sure_other_key(x, y), do: not is_map(x) or Map.get(Map.put(x, :a, y), :b) === Map.get(x, :b)

  def trap_put_order(x, y),
    do:
      not (is_map(x) and is_atom(y)) or
        Map.put(Map.put(x, :a, 1), y, 2) === Map.put(Map.put(x, y, 2), :a, 1)

  def trap_delete(x, y), do: not is_map(x) or Map.delete(Map.put(x, :a, y), :a) === x
  # A key with the value nil is there.
  def trap_get_nil(x, _), do: not is_map(x) or Map.get(x, :a) != nil or not Map.has_key?(x, :a)
  def trap_string_key(x, _), do: not is_map(x) or Map.get(x, "a") === Map.get(x, :a)
  def trap_merge(x, y), do: not (is_map(x) and is_map(y)) or Map.merge(x, y) === Map.merge(y, x)
  def trap_key_order(x, _), do: Map.keys(%{x => 1, 5 => 2}) === [x, 5]
  def trap_update_missing(x, _), do: not is_map(x) or %{x | a: 1}.a == 1
  def sure_update(x, _), do: not (is_map(x) and is_map_key(x, :a)) or %{x | a: 1}.a == 1
  # Structs are maps with a name, and `x[:a]` treats them by other rules.
  def trap_access(x, _), do: not is_map(x) or x[:a] === Map.get(x, :a)
  def sure_access(x, _), do: not (is_map(x) and not is_struct(x)) or x[:a] === Map.get(x, :a)
  def sure_access_nil(x, _), do: x !== nil or x[:a] === nil

  # -- Structs -------------------------------------------------------------------------------------

  def sure_struct(x, _), do: %Point{x: x}.x === x and %Point{x: x}.y === nil

  def sure_struct_is_a_map(x, y),
    do: %Point{x: x, y: y} === %{__struct__: Point, x: x, y: y}

  def sure_struct_and_map(x, y), do: identity(%Point{x: x, y: y}) !== %{x: x, y: y}
  def sure_struct_and_map_loosely(x, y), do: identity(%Point{x: x, y: y}) != %{x: x, y: y}
  def sure_same_fields(x, y), do: %{b: y, a: x} === %{a: x, b: y}
  def trap_same_fields(x, y), do: %{b: y, a: x} !== %{a: y, b: x}
  def trap_struct_and_map(x, _), do: not is_map(x) or x !== %{__struct__: Point, x: 0, y: nil}
  def trap_struct_name(x, _), do: not is_map(x) or not is_map_key(x, :__struct__) or is_struct(x)
  def trap_struct_pattern(x, _), do: not match?(%_{}, x) or match?(%Point{}, x)

  # -- Patterns ------------------------------------------------------------------------------------

  def sure_same_name(x, y), do: not match?({a, a}, {x, y}) or x === y
  def trap_same_name(x, y), do: x != y or match?({a, a}, {x, y})
  def trap_literal(x, _), do: x != 1 or match?(1, x)
  def trap_map_pattern(x, _), do: not match?(%{}, x) or x == %{}
  def sure_guard_failure(x, _), do: guarded(x) == :no or is_list(x)
  def trap_guard_failure(x, _), do: guarded(x) == :yes or not is_list(x)
  defp guarded(x) when hd(x) == 1, do: :yes
  defp guarded(_), do: :no

  # -- Text ----------------------------------------------------------------------------------------

  def sure_join(x, y),
    do: not (is_binary(x) and is_binary(y)) or byte_size(x <> y) == byte_size(x) + byte_size(y)

  def sure_join_twice(x, y),
    do: not (is_binary(x) and is_binary(y)) or x <> y <> "c" === x <> y <> "c"

  def trap_join_swap(x, y), do: not (is_binary(x) and is_binary(y)) or x <> y === y <> x
  # "a" <> "bc" is the same text as "ab" <> "c".
  def trap_join_parts(x, y),
    do: not (is_binary(x) and is_binary(y)) or x <> y !== "ab" or x === "a" or y == "ab"

  def trap_upcase(x, _), do: not is_binary(x) or byte_size(String.upcase(x)) == byte_size(x)
  def trap_empty_text(x, _), do: not is_binary(x) or byte_size(x) > 0
  def sure_prefix(x, _), do: not (is_binary(x) and match?("ab" <> _, x)) or byte_size(x) >= 2
  def trap_prefix(x, _), do: not (is_binary(x) and byte_size(x) >= 2) or match?("ab" <> _, x)
  def trap_byte(x, _), do: not match?(<<_>>, x) or x === "a"

  def trap_interpolation(x, y),
    do: x === y or not (is_atom(x) and is_binary(y)) or "#{x}" !== "#{y}"

  # -- Functions ----------------------------------------------------------------------------------

  def sure_call(x, y), do: (fn a -> {a, y} end).(x) === {x, y}
  # Two functions with the same text are not the same function.
  def trap_two_places(x, _) do
    {f, g} = {fn -> x end, fn -> x end}
    f == g
  end

  def sure_one_place(x, _), do: make(x) == make(x)
  def sure_captures(_, _), do: (&String.length/1) === (&String.length/1)
  def trap_function_loose(x, y), do: make(x) != make(y) or x === y
  defp make(x), do: fn -> x end

  # The function inside belongs to the place where it is written, not to the function that calls the outer one.
  def trap_nested_place(x, _) do
    {one, two} = call_and_make(x, fn -> fn -> {:a, x} end end)
    one === two
  end

  defp call_and_make(x, make), do: {(fn f -> f.() end).(make), fn -> {:b, x} end}

  def trap_two_comprehensions(x, _),
    do: not is_list(x) or for(a <- x, do: {a, 1}) === for(a <- x, do: {a, 2})

  # -- What happens, and in which order ------------------------------------------------------------

  # The world does not answer the same question in the same way twice.
  def trap_ask_twice(x, _), do: random(x) === random(x)

  # It may not answer at all, and no handler helps then. So this holds only if the call returns.
  def returning_ask_once(x, _) do
    a = random(x)
    a === a
  catch
    _, _ -> true
  end

  # A failure on the way makes the whole claim fail, even if its value is not used.
  def trap_unused_failure(x, _),
    do:
      (
        _ = 1 + x
        true
      )

  def trap_unknown_may_fail(x, _),
    do:
      (
        _ = ask(x)
        true
      )

  def sure_rescue(x, _),
    do:
      (try do
         _ = 1 + x
         true
       rescue
         _ -> true
       end)

  def trap_rescue(x, _),
    do:
      (try do
         _ = 1 + x
         true
       rescue
         _ -> false
       end)

  def trap_rescue_throw(x, _),
    do:
      (try do
         if(x == 1, do: throw(:one))
         true
       rescue
         _ -> true
       end)

  def sure_catch(x, _),
    do:
      (try do
         throw(x)
       catch
         y -> y === x
       end)

  def trap_after(x, _),
    do:
      (try do
         true
       after
         1 + x
       end)

  def trap_rescue_kind(x, _),
    do:
      (try do
         Map.fetch!(%{a: 1}, x) == 1
       rescue
         _ in ArgumentError -> true
       end)

  # A part that nobody uses can fail as well, wherever it stands.
  def trap_unused_in_a_list(x, _),
    do:
      (
        _ = [:a, 1 + x]
        true
      )

  def trap_unused_argument(x, _),
    do:
      (
        _ = make(1 + x)
        true
      )

  def trap_unused_call(x, _),
    do:
      (
        _ = successor(x)
        true
      )

  defp successor(x), do: x + 1

  def sure_exit(x, _),
    do:
      (try do
         exit(x)
       catch
         :exit, y -> y === x
       end)

  # `rescue` is for errors only.
  def trap_exit(x, _),
    do:
      (try do
         if(x == 1, do: exit(:done))
         true
       rescue
         _ -> true
       end)

  # -- Choosing ------------------------------------------------------------------------------------

  def sure_with(x, _) do
    with {:ok, a} <- x do
      {:ok, a} === x
    else
      other -> other === x and not ok?(x)
    end
  end

  # Without an `else`, a value that does not match is the result.
  def trap_with(x, _), do: with({:ok, _} <- x, do: true) === true
  def sure_with_result(x, _), do: ok?(x) or with({:ok, _} <- x, do: true) === x
  defp ok?(x), do: match?({:ok, _}, x)

  def sure_cond(x, _) do
    cond do
      is_integer(x) -> true
      x -> identity(x) !== nil
      :else -> x in [nil, false]
    end
  end

  defp identity(x), do: x

  def trap_cond(x, _) do
    cond do
      is_integer(x) -> true
      is_atom(x) -> true
    end
  end

  def sure_first_clause(x, _) do
    case x do
      {_, _} -> is_tuple(x)
      _ -> not ok?(x)
    end
  end

  def trap_no_clause(x, _) do
    case x do
      1 -> true
      nil -> true
    end
  end

  def sure_for(x, y), do: for(a <- [x, y], do: {a, x}) === [{x, x}, {y, x}]
  # What does not match the pattern, or does not pass the filter, is left out.
  def trap_for_pattern(x, y), do: length(for {_, _} = a <- [x, y], do: a) == 2
  def trap_for_filter(x, y), do: for(a <- [x, y], a, do: a) === [x, y]

  # -- Names ---------------------------------------------------------------------------------------

  def sure_same_variable(x, y) do
    a = x
    a = {a, y}
    a === {x, y}
  end

  # What is bound inside of a branch is gone after it.
  def sure_inner_variable(x, y) do
    a = x

    if y do
      a = 1
      make(a)
    end

    a === x
  end

  def trap_inner_variable(x, y) do
    a = x

    b =
      if y do
        a = make(a)
        a
      else
        a
      end

    a === b
  end

  def sure_text_of_a_function(x, _),
    do: x !== (&String.length/1) or x !== :"&String.length/1"

  # Names with the characters that quote and end things for the solver.
  def unquote(:"sure_|odd\\ (;\"")(x, _), do: x !== :"(assert false)" or is_atom(x)
  def unquote(:"trap_|odd) (assert false")(x, _), do: x !== :"|)(assert false)|"

  # -- Functions that the compiler makes -------------------------------------------------------------

  defp with_default(x, y \\ :b), do: {x, y}
  def sure_default(x, y), do: with_default(x) === {x, :b} and with_default(x, y) === {x, y}
  def trap_default(x, y), do: with_default(x) === with_default(x, y)

  @doc false
  def wrapped(x), do: {:first, x}
  defoverridable wrapped: 1
  def wrapped(x), do: {:second, super(x)}

  def sure_super(x, _), do: wrapped(x) === {:second, {:first, x}}
  def trap_super(x, _), do: wrapped(x) === {:second, x} or is_atom(x)

  # -- Messages --------------------------------------------------------------------------------------

  def trap_receive(x, _) do
    send(self(), {__MODULE__, x})

    receive do
      {__MODULE__, y} -> y !== nil
    end
  end

  # -- Limits of what is read ----------------------------------------------------------------------

  def trap_long_list(x, _), do: not (is_list(x) and proper(x)) or length(x) < 5
  def trap_recursion(x, _), do: not (is_integer(x) and x >= 0 and x < 50) or down(x) == 1
  defp down(0), do: 0
  defp down(n) when n > 0 and n < 20, do: down(n - 1)
  defp down(_), do: 1

  defp proper(x), do: match?({:ok, _}, try_length(x))

  defp try_length(x),
    do:
      (try do
         {:ok, length(x)}
       rescue
         _ -> :error
       end)

  defp same(left, right), do: outcome(left) === outcome(right)

  defp outcome(fun),
    do:
      (try do
         {:ok, fun.()}
       rescue
         _ -> :raised
       end)
end
