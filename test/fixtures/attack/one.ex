defmodule Sequent.Attack.One do
  @spec chk(integer) :: :ok
  def chk(n) when n > 0, do: :ok

  @spec pos!(integer) :: true
  def pos!(n) when n > 0, do: true

  def pos?(n), do: n > 0

  def pos_q(n), do: n > 0 or n <= 0

  @spec inv_div(integer) :: integer
  def inv_div(n), do: div(100, n)

  @spec c(integer) :: integer
  def c(n) when n > 0, do: 1

  @spec ok_c(integer) :: boolean
  def ok_c(_), do: true

  @spec h(integer) :: integer
  def h(n), do: n + 1

  @spec down(non_neg_integer) :: integer
  def down(0), do: 0
  def down(n), do: down(n - 1)

  def pinned(a, b) do
    case a do
      ^b -> false
      _ -> true
    end
  end

  def isb(<<_::binary>>), do: true
  def isb(_), do: false

  @spec same_tag(atom, {:ok, integer} | {:error, integer}) :: boolean
  def same_tag(x, {x, _}), do: true
  def same_tag(_, _), do: false
end

defmodule Sequent.Attack.One.Laws do
  alias Sequent.Attack.One, as: L

  def inputs do
    [
      eq_float: [1, 1.0],
      eq_int_float: [1.0],
      union_ranges: [12],
      union_ranges_tuple: [{:ok, 12}],
      overloaded: [:a],
      name_q: [-1],
      inv_prefix: [0],
      ok_clash: [0],
      module_clash: [1],
      pin_int: [1, 1],
      pin_via_helper: [:a, :a],
      lit_call_dropped: [0],
      lit_spec_true: [0],
      is_integer_dropped: [0],
      cmp_dropped: [0],
      case_guard_bool: [true],
      double_true: [false],
      down_outside: [-1],
      down_induction: [-1],
      binary_whole: [5],
      tag_repeat: [:foo, {:ok, 1}],
      float_pattern: [1.0],
      guard_float: [6.0],
      bitstring: [<<1::1>>],
      bitstring_type: [<<1::1>>],
      elem_negative: [3],
      map_update_twice: [%{a: 0}],
      map_get_dup: [0],
      map_get_eager: [0],
      map_default_eager: [0],
      repeat_16: [<<0, 1, 0, 2>>],
      wide_literal: [<<0, 1>>],
      empty_list_pat_on_bin: [""],
      is_boolean_in_union: [true]
    ]
  end

  @spec eq_float(term, term) :: boolean
  def eq_float(a, b), do: a == b == (a === b)

  @spec eq_int_float(term) :: boolean
  def eq_int_float(x), do: x != 1 or is_integer(x)

  @spec union_ranges(0..5 | 10..20 | nil) :: boolean
  def union_ranges(x), do: x == nil or x <= 5

  @spec union_ranges_tuple({:ok, 0..5} | {:ok, 10..20} | nil) :: boolean
  def union_ranges_tuple(x) do
    case x do
      nil -> true
      {:ok, n} -> n <= 5
    end
  end

  @spec overloaded(integer) :: boolean
  @spec overloaded(atom) :: boolean
  def overloaded(x), do: is_integer(x)

  @spec name_q(integer) :: boolean
  def name_q(n), do: L.pos_q(n) and L.pos?(n)

  @spec inv_prefix(integer) :: boolean
  def inv_prefix(n), do: L.inv_div(n) == L.inv_div(n)

  @spec ok_clash(integer) :: boolean
  def ok_clash(n), do: L.ok_c(n) and L.c(n) == L.c(n)

  @spec h(integer) :: integer
  def h(n), do: n

  @spec module_clash(integer) :: boolean
  def module_clash(n), do: h(n) == L.h(n)

  @spec pin_int(integer, integer) :: boolean
  def pin_int(a, b) do
    case a do
      ^b -> false
      _ -> true
    end
  end

  @spec pin_via_helper(atom, atom) :: boolean
  def pin_via_helper(a, b), do: L.pinned(a, b)

  @spec lit_call_dropped(integer) :: boolean
  def lit_call_dropped(n), do: L.chk(n) == :ok

  @spec lit_spec_true(integer) :: boolean
  def lit_spec_true(n), do: L.pos!(n)

  @spec is_integer_dropped(integer) :: boolean
  def is_integer_dropped(n), do: is_integer(div(10, n))

  @spec cmp_dropped(integer) :: boolean
  def cmp_dropped(n), do: div(10, n) < :infinity

  @spec case_guard_bool(boolean) :: boolean
  def case_guard_bool(b) do
    case b do
      x when x == true -> not x
      _ -> true
    end
  end

  @spec double_true(boolean) :: boolean
  def double_true(b) do
    case b do
      true -> true
      true -> true
    end
  end

  @spec down_outside(integer) :: boolean
  def down_outside(n), do: L.down(n) == L.down(n)

  @spec down_induction(integer) :: boolean
  def down_induction(n), do: n >= 0 and L.down(n) == 0

  @spec binary_whole(integer | binary) :: boolean
  def binary_whole(x), do: L.isb(x)

  @spec tag_repeat(atom, {:ok, integer} | {:error, integer}) :: boolean
  def tag_repeat(x, t), do: L.same_tag(x, t)

  @spec float_pattern(term) :: boolean
  def float_pattern(x) do
    case x do
      1.0 -> false
      _ -> true
    end
  end

  @spec guard_float(term) :: boolean
  def guard_float(x) when is_integer(x), do: true
  def guard_float(x) when x > 5 and x < :a, do: false
  def guard_float(_), do: true

  @spec bitstring(term) :: boolean
  def bitstring(x), do: is_bitstring(x) == is_binary(x)

  @spec bitstring_type(<<_::_*1>>) :: boolean
  def bitstring_type(x), do: is_binary(x)

  @spec elem_negative(integer) :: boolean
  def elem_negative(n), do: :erlang.element(0, {1, n}) == n

  @spec map_update_twice(%{a: integer}) :: boolean
  def map_update_twice(m), do: %{m | a: 1, a: 2}.a == 1

  @spec map_get_dup(integer) :: boolean
  def map_get_dup(n), do: Map.get(%{n => 1, 0 => 2}, n, 0) == 1

  @spec map_get_eager(integer) :: boolean
  def map_get_eager(n), do: Map.get(%{1 => div(10, n)}, 2, 0) == 0

  @spec map_default_eager(integer) :: boolean
  def map_default_eager(n), do: Map.get(%{1 => 5}, 1, div(10, n)) == 5

  @spec repeat_16(binary) :: boolean
  def repeat_16(b) do
    case b do
      <<n::16, n::16>> -> true
      <<_, _, _, _>> -> false
      _ -> true
    end
  end

  @spec wide_literal(binary) :: boolean
  def wide_literal(b) do
    case b do
      <<65537::16>> -> true
      <<0, 1>> -> false
      _ -> true
    end
  end

  @spec empty_list_pat_on_bin(binary) :: boolean
  def empty_list_pat_on_bin(b) do
    case b do
      [] -> true
      "" -> false
      _ -> true
    end
  end

  @spec is_boolean_in_union(atom | binary) :: boolean
  def is_boolean_in_union(x), do: not is_boolean(x)
end
