defmodule Sequent.Attack.Four do
  @spec same(integer, atom) :: boolean
  def same(x, x), do: true
  def same(_, _), do: false

  @spec chk(integer) :: :ok
  def chk(n) when n > 0, do: :ok

  @spec st(integer) :: :ok | :error
  def st(n), do: chk(n)

  @spec lenb(binary) :: boolean
  def lenb(b) when length(b) >= 0, do: true
  def lenb(_), do: false

  @spec part(integer) :: integer
  @spec part(atom) :: atom
  def part(x) when is_integer(x), do: x
  def part(_), do: :none

  @spec both(boolean, boolean) :: boolean
  def both(a, b) do
    case a do
      x when x == b -> not b
      _ -> true
    end
  end

  @spec mean([integer]) :: integer
  def mean(xs), do: div(Enum.sum(xs), length(xs))

  @spec skip(integer, integer) :: integer
  def skip(n, k) when n <= 0, do: k
  def skip(n, k), do: skip(n - k, k)

  @spec shrink([integer]) :: [integer]
  def shrink([]), do: []
  def shrink(xs), do: shrink(Enum.filter(xs, fn x -> x > 0 end))

  @spec ack(non_neg_integer, non_neg_integer) :: integer
  def ack(0, n), do: n + 1
  def ack(m, 0), do: ack(m - 1, 1)
  def ack(m, n), do: ack(m - 1, ack(m, n - 1))
end

defmodule Sequent.Attack.Four.Laws do
  alias Sequent.Attack.Four, as: L

  def inputs do
    [
      int_atom_same: [27999, :foo],
      count_bin: ["a"],
      length_bin: ["a"],
      reverse_bin: ["a"],
      append_bin: ["a", "b"],
      empty_bin: [""],
      guard_length_bin: ["a"],
      sort_key_lazy: [0],
      lists_count: [[1]],
      map_arity: [[1]],
      reduce_arity: [[1]],
      lit_into_union: [0],
      guard_other_var: [true, true],
      mean: [[]],
      skip: [1, 0],
      shrink: [[1]],
      ack: [0, 0],
      self_rec: [5],
      case_tuple_call: [0],
      overloaded_callee: [:a],
      all_truthy: [[nil]],
      term_list_pattern: [[1.0]],
      term_int_default: [2.0],
      member_float: [1.0],
      filter_fn_pin: [1, [1]],
      lit_key_raise: [0],
      sized_type: [<<5::3>>],
      nested_ranges: [[[12]]],
      neg_literal_div: [7],
      big_trunc: [256],
      if_atom: [false],
      unless_nil: [nil],
      sum_order: [[1, -5]],
      reduce_order: [[1, 2]],
      tl_len: [[]],
      with_no_else: [{:error, 1}],
      fn_clause: [[-1]],
      prefix_pattern: ["ab"],
      order_mixed: [[]],
      eq_any_list: [[1.0]]
    ]
  end

  @spec int_atom_same(integer, atom) :: boolean
  def int_atom_same(n, a), do: n != 27999 or a != :foo or L.same(n, a)

  @spec count_bin(binary) :: boolean
  def count_bin(b), do: Enum.count(b) == byte_size(b)

  @spec length_bin(binary) :: boolean
  def length_bin(b), do: length(b) == byte_size(b)

  @spec reverse_bin(binary) :: boolean
  def reverse_bin(b), do: b != "a" or Enum.reverse(b) == "a"

  @spec append_bin(binary, binary) :: boolean
  def append_bin(a, b), do: a ++ b == a <> b

  @spec empty_bin(binary) :: boolean
  def empty_bin(b), do: Enum.empty?(b) == (b == "")

  @spec guard_length_bin(binary) :: boolean
  def guard_length_bin(b), do: L.lenb(b)

  @spec sort_key_lazy(integer) :: boolean
  def sort_key_lazy(n), do: Enum.sort_by([n], fn x -> div(10, x) end) == [n]

  @spec lists_count([integer]) :: boolean
  def lists_count(xs), do: :lists.count(xs) == length(xs)

  @spec map_arity([integer]) :: boolean
  def map_arity(xs), do: length(Enum.map(xs, fn _, _ -> 1 end)) == length(xs)

  @spec reduce_arity([integer]) :: boolean
  def reduce_arity(xs), do: Enum.reduce(xs, 0, fn _ -> 0 end) == 0

  @spec lit_into_union(integer) :: boolean
  def lit_into_union(n), do: L.st(n) == :ok

  @spec guard_other_var(boolean, boolean) :: boolean
  def guard_other_var(a, b), do: L.both(a, b) or not a

  @spec mean([integer]) :: boolean
  def mean(xs), do: L.mean(xs) == L.mean(xs)

  @spec skip(integer, integer) :: boolean
  def skip(n, k), do: L.skip(n, k) == k

  @spec shrink([integer]) :: boolean
  def shrink(xs), do: L.shrink(xs) == []

  @spec ack(non_neg_integer, non_neg_integer) :: boolean
  def ack(m, n), do: L.ack(m, n) > n + 1

  @spec self_rec(non_neg_integer) :: boolean
  def self_rec(0), do: true
  def self_rec(n), do: n != 5 and self_rec(n - 1)

  @spec case_tuple_call(integer) :: boolean
  def case_tuple_call(n) do
    case {L.chk(n), n} do
      {:ok, m} -> m == n
    end
  end

  @spec overloaded_callee(atom) :: boolean
  def overloaded_callee(a), do: L.part(a) == a

  @spec all_truthy([boolean | nil]) :: boolean
  def all_truthy(xs), do: Enum.all?(xs, fn x -> x != nil end)

  @spec term_list_pattern(term) :: boolean
  def term_list_pattern(x) do
    case x do
      [1.0 | _] -> false
      _ -> true
    end
  end

  @spec term_int_default(term) :: boolean
  def term_int_default(x), do: if(x == 2, do: is_integer(x), else: true)

  @spec member_float(term) :: boolean
  def member_float(x), do: x != 1 or x in [1, 2]

  @spec filter_fn_pin(integer, [integer]) :: boolean
  def filter_fn_pin(a, xs) do
    Enum.count(xs, fn
      ^a -> true
      _ -> false
    end) == 0
  end

  @spec lit_key_raise(integer) :: boolean
  def lit_key_raise(n), do: Map.get(%{1 => 2, div(10, n) => 3}, 1, 0) in [2, 3]

  @spec sized_type(<<_::3>>) :: boolean
  def sized_type(b), do: is_binary(b)

  @spec nested_ranges([[0..5] | [10..20] | nil]) :: boolean
  def nested_ranges(xs) do
    Enum.all?(xs, fn
      nil -> true
      [] -> true
      [x | _] -> x <= 5
    end)
  end

  @spec neg_literal_div(integer) :: boolean
  def neg_literal_div(n), do: div(n, -2) == -div(n, 2) - 1 or n == 0

  @spec big_trunc(integer) :: boolean
  def big_trunc(n), do: <<n::16>> == <<0, n>>

  @spec if_atom(atom) :: boolean
  def if_atom(a), do: if(a, do: true, else: a == nil)

  @spec unless_nil(integer | nil) :: boolean
  def unless_nil(x), do: if(x, do: true, else: x == false)

  @spec sum_order([integer]) :: boolean
  def sum_order(xs), do: Enum.sum(xs) >= 0 or Enum.all?(xs, fn x -> x < 0 end)

  @spec reduce_order([integer]) :: boolean
  def reduce_order(xs),
    do:
      Enum.reduce(xs, 0, fn x, a -> x - a end) ==
        Enum.reduce(Enum.reverse(xs), 0, fn x, a -> x - a end)

  @spec tl_len([integer]) :: boolean
  def tl_len(xs), do: length(tl(xs)) == length(xs) - 1

  @spec with_no_else({:ok, integer} | {:error, integer}) :: boolean
  def with_no_else(r), do: with({:ok, n} <- r, do: {:ok, n}) == {:ok, 1} or match?({:ok, _}, r)

  @spec fn_clause([integer]) :: boolean
  def fn_clause(xs), do: length(Enum.map(xs, fn x when x >= 0 -> x end)) == length(xs)

  @spec prefix_pattern(binary) :: boolean
  def prefix_pattern(b) do
    case b do
      "a" <> r -> r == ""
      _ -> true
    end
  end

  @spec order_mixed([integer]) :: boolean
  def order_mixed(xs), do: xs > nil and xs != []

  @spec eq_any_list([term]) :: boolean
  def eq_any_list(xs), do: xs != [1] or Enum.all?(xs, fn x -> is_integer(x) end)
end
