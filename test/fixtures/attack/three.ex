defmodule Sequent.Attack.Three do
  defmodule S do
    @moduledoc false
    defstruct a: 0
  end

  @spec collatz(integer) :: integer
  def collatz(1), do: 1
  def collatz(n) when rem(n, 2) == 0, do: collatz(div(n, 2))
  def collatz(n), do: collatz(3 * n + 1)

  @spec up_down(integer, integer) :: integer
  def up_down(0, _), do: 0
  def up_down(a, b) when a > b, do: up_down(a - 1, b)
  def up_down(a, b), do: up_down(a + 1, b)

  @spec rot([integer]) :: integer
  def rot([]), do: 0
  def rot([x | xs]) when x > 0, do: rot(xs)
  def rot([x | xs]), do: rot(xs ++ [x])

  @spec gcd(integer, integer) :: integer
  def gcd(a, 0), do: a
  def gcd(a, b), do: gcd(b, rem(a, b))

  @spec even(non_neg_integer) :: boolean
  def even(0), do: true
  def even(n), do: odd(n - 1)

  @spec odd(non_neg_integer) :: boolean
  def odd(0), do: false
  def odd(n), do: even(n - 1)

  @spec count_down(integer) :: non_neg_integer
  def count_down(0), do: -1
  def count_down(n) when n > 0, do: count_down(n - 1)
  def count_down(n), do: n

  @spec clamp(integer) :: 0..10
  def clamp(n) when n > 10, do: 10
  def clamp(n), do: n

  @spec sumto(non_neg_integer) :: non_neg_integer
  def sumto(0), do: 0
  def sumto(n), do: n + sumto(n - 1)

  @spec dup(non_neg_integer, integer) :: [integer]
  def dup(0, _), do: []
  def dup(n, x), do: [x | dup(n - 1, x)]

  @spec half([integer]) :: [integer]
  def half([a, _ | t]), do: [a | half(t)]
  def half([]), do: []
end

defmodule Sequent.Attack.Three.Laws do
  alias Sequent.Attack.Three, as: L

  def inputs do
    [
      case_subject_hash: [1],
      struct_var: [%Sequent.Attack.Three.S{a: 1}],
      any_pin: [1, [1]],
      with_pin: [1, 1],
      collatz: [0],
      up_down: [1, 1],
      rot: [[0]],
      gcd_positive: [-2, 0],
      even: [1],
      wrong_spec_rec: [0],
      wrong_range: [-1],
      sumto_outside: [0],
      dup_len: [-1],
      half_raises: [[1]],
      stable_desc: [[{1, 1}, {1, 2}]],
      sort_by_order: [[2, 1]],
      uniq_last: [[1, 2, 1]],
      reduce_empty: [[]],
      reduce_while: [[-1]],
      signed: [<<200>>],
      little: [256],
      neg_byte: [-1],
      nibble: [<<16>>],
      improper: [[1 | 2]],
      with_else: [{:error, -1}],
      for_filter: [[-1]],
      for_uniq: [[1, 1]],
      floor_div: [-3, 2],
      div_neg: [-7, -2],
      rem_sign: [-7, 2],
      kw_first: [[a: 1, a: 2]],
      at_negative: ["a", -1],
      enum_at: [[], 0],
      take_neg: [[1, 2], -1],
      order_nil: [nil],
      order_str: ["b", "aa"],
      atom_order: [:b, :a],
      nested_tuple_float: [{1}, {1.0}],
      term_list_float: [[1], [1.0]],
      bxor: [1],
      and_nil: [nil],
      or_default: [0],
      struct_eq: [%Sequent.Attack.Three.S{a: 1}],
      prefix: ["ab", "b"],
      concat: ["a", "b"],
      mapcat: [[1, 1]],
      fold_right: [[1, 2]],
      overlap_tuple: [{:ok, 0}],
      max_nil: [nil],
      utf8_len: ["é"],
      string_length: ["é"],
      guard_or_raise: [[]],
      member_empty: [[]],
      chained_rebind: [1],
      cond_nil: [nil]
    ]
  end

  @spec case_subject_hash(integer) :: boolean
  def case_subject_hash(n) do
    case n * 982_748_878_924 do
      x ->
        case n * 428_437_242_215 do
          y -> x == y
        end
    end
  end

  @spec struct_var(%L.S{a: integer}) :: boolean
  def struct_var(s) do
    case s do
      %_{} -> false
      _ -> true
    end
  end

  @spec any_pin(integer, [integer]) :: boolean
  def any_pin(a, xs), do: Enum.any?(xs, &match?(^a, &1)) == false

  @spec with_pin(integer, integer) :: boolean
  def with_pin(a, b) do
    with ^a <- b do
      false
    else
      _ -> true
    end
  end

  @spec collatz(integer) :: boolean
  def collatz(n), do: L.collatz(n) == 1

  @spec up_down(integer, integer) :: boolean
  def up_down(a, b), do: L.up_down(a, b) == 0

  @spec rot([integer]) :: boolean
  def rot(xs), do: L.rot(xs) == 0

  @spec gcd_positive(integer, integer) :: boolean
  def gcd_positive(a, b), do: L.gcd(a, b) >= 0

  @spec even(non_neg_integer) :: boolean
  def even(n), do: L.even(n)

  @spec wrong_spec_rec(integer) :: boolean
  def wrong_spec_rec(n), do: L.count_down(n) >= 0

  @spec wrong_range(integer) :: boolean
  def wrong_range(n), do: L.clamp(n) in 0..10

  @spec sumto_outside(non_neg_integer) :: boolean
  def sumto_outside(n), do: L.sumto(n - 1) == L.sumto(n - 1)

  @spec dup_len(integer) :: boolean
  def dup_len(n), do: n >= -5 and length(L.dup(n, 7)) >= 0

  @spec half_raises([integer]) :: boolean
  def half_raises(xs), do: length(L.half(xs)) <= length(xs)

  @spec stable_desc([{integer, integer}]) :: boolean
  def stable_desc(xs),
    do:
      Enum.sort_by(xs, fn {k, _} -> k end, :desc) ==
        Enum.reverse(Enum.sort_by(xs, fn {k, _} -> k end))

  @spec sort_by_order([integer]) :: boolean
  def sort_by_order(xs), do: Enum.sort_by(xs, fn x -> x end) == xs

  @spec uniq_last([integer]) :: boolean
  def uniq_last(xs), do: Enum.uniq(Enum.reverse(xs)) == Enum.reverse(Enum.uniq(xs))

  @spec reduce_empty([integer]) :: boolean
  def reduce_empty(xs), do: Enum.reduce(xs, fn x, a -> x + a end) == Enum.sum(xs)

  @spec reduce_while([integer]) :: boolean
  def reduce_while(xs),
    do:
      Enum.reduce_while(xs, 0, fn x, a -> if(x < 0, do: {:halt, a}, else: {:cont, a + x}) end) ==
        Enum.sum(xs)

  @spec signed(binary) :: boolean
  def signed(b) do
    case b do
      <<x::signed-size(8)>> -> x >= 0
      _ -> true
    end
  end

  @spec little(integer) :: boolean
  def little(n), do: <<n::little-16>> == <<n::big-16>>

  @spec neg_byte(integer) :: boolean
  def neg_byte(n) do
    <<b::16>> = <<n::16>>
    b == n or n > 65535
  end

  @spec nibble(binary) :: boolean
  def nibble(b) do
    case b do
      <<h::4, _::4>> -> h == 0
      _ -> true
    end
  end

  @spec improper(term) :: boolean
  def improper(x) do
    case x do
      [_ | t] -> is_list(t)
      _ -> true
    end
  end

  @spec with_else({:ok, integer} | {:error, integer}) :: boolean
  def with_else(r) do
    with {:ok, n} <- r, true <- n == n do
      true
    else
      {:error, n} -> n >= 0
      false -> false
    end
  end

  @spec for_filter([integer]) :: boolean
  def for_filter(xs), do: for(x <- xs, x > 0, do: x) == xs

  @spec for_uniq([integer]) :: boolean
  def for_uniq(xs), do: for(x <- xs, uniq: true, do: x) == for(x <- xs, do: x)

  @spec floor_div(integer, integer) :: boolean
  def floor_div(a, b), do: b == 0 or div(a, b) * b <= a

  @spec div_neg(integer, integer) :: boolean
  def div_neg(a, b), do: b == 0 or div(a, b) * b + rem(a, b) != a or rem(a, b) >= 0

  @spec rem_sign(integer, integer) :: boolean
  def rem_sign(a, b), do: b <= 0 or rem(a, b) >= 0

  @spec kw_first([{atom, integer}]) :: boolean
  def kw_first(l), do: Keyword.get(l, :a, 0) == Keyword.get(Enum.reverse(l), :a, 0)

  @spec at_negative(binary, integer) :: boolean
  def at_negative(b, i), do: i >= byte_size(b) or :binary.at(b, i) >= 0

  @spec enum_at([integer], integer) :: boolean
  def enum_at(xs, i), do: Enum.at(xs, i) != nil

  @spec take_neg([integer], integer) :: boolean
  def take_neg(xs, n), do: Enum.take(xs, n) == [] or n > 0

  @spec order_nil(integer | nil) :: boolean
  def order_nil(x), do: x < 0 or x >= 0 == is_integer(x)

  @spec order_str(binary, binary) :: boolean
  def order_str(a, b), do: byte_size(a) >= byte_size(b) or a <= b

  @spec atom_order(atom, atom) :: boolean
  def atom_order(a, b), do: a <= b

  @spec nested_tuple_float({term}, {term}) :: boolean
  def nested_tuple_float(a, b), do: a != b or a === b

  @spec term_list_float([term], [term]) :: boolean
  def term_list_float(a, b), do: a != b or a === b

  @spec bxor(integer) :: boolean
  def bxor(n), do: Bitwise.bxor(n, 1) > n

  @spec and_nil(integer | nil) :: boolean
  def and_nil(x), do: (x && x == x) == true

  @spec or_default(integer | nil) :: boolean
  def or_default(x), do: (x || 1) != 0

  @spec struct_eq(%L.S{a: integer}) :: boolean
  def struct_eq(s), do: %{s | a: 0} == s

  @spec prefix(binary, binary) :: boolean
  def prefix(a, b), do: String.starts_with?(a, b) or byte_size(b) > byte_size(a)

  @spec concat(binary, binary) :: boolean
  def concat(a, b), do: a <> b == b <> a

  @spec mapcat([integer]) :: boolean
  def mapcat(xs), do: Enum.count(xs, fn x -> x == 1 end) <= 1

  @spec fold_right([integer]) :: boolean
  def fold_right(xs), do: Enum.reduce(xs, [], fn x, a -> [x | a] end) == xs

  @spec overlap_tuple({atom, integer} | {:ok, integer} | nil) :: boolean
  def overlap_tuple(x) do
    case x do
      {:ok, _} -> false
      _ -> true
    end
  end

  @spec max_nil(integer | nil) :: boolean
  def max_nil(x), do: max(x, 0) >= 0 and x != nil

  @spec utf8_len(String.t()) :: boolean
  def utf8_len(s), do: s != "é" or byte_size(s) == 1

  @spec string_length(String.t()) :: boolean
  def string_length(s), do: String.length(s) == byte_size(s)

  def gr(xs) when hd(xs) == 1 or xs == [], do: true
  def gr([_ | _]), do: true
  def gr(_), do: false

  @spec guard_or_raise([integer]) :: boolean
  def guard_or_raise(xs), do: gr(xs)

  @spec member_empty([integer]) :: boolean
  def member_empty(xs), do: Enum.member?(xs, 0) or Enum.any?(xs, fn x -> x != 0 end)

  @spec chained_rebind(integer) :: boolean
  def chained_rebind(n) do
    m = n
    n = if(n > 0, do: m + 1, else: m)
    n == m
  end

  @spec cond_nil(integer | nil) :: boolean
  def cond_nil(x) do
    cond do
      x == nil -> false
      x -> true
    end
  end
end
