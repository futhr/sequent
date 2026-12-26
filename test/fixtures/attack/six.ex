defmodule Sequent.Attack.Six do
  @spec nth([integer], integer) :: integer
  def nth(xs, 0), do: hd(xs)
  def nth(xs, n), do: nth(tl(xs), n - 1)

  @spec down2(non_neg_integer, integer) :: integer
  def down2(0, a), do: a
  def down2(n, a), do: down2(n - 1, a + 1)

  def low?(x) when x > [], do: false
  def low?(_), do: true

  def go!(n), do: n > 0

  def go_x(n), do: n > 0 or n <= 0

  @spec m91(integer) :: integer
  def m91(n) when n > 100, do: n - 10
  def m91(n), do: m91(m91(n + 11))

  @spec zig(integer, integer) :: integer
  def zig(a, b) when a <= b, do: 0
  def zig(a, b) when rem(a, 2) == 0, do: zig(a - 1, b)
  def zig(a, b), do: zig(a + 1, b)

  @spec tree(integer) :: integer
  def tree(n) when n <= 0, do: 0
  def tree(n), do: Enum.sum(Enum.map([n - 1, n], fn k -> tree(k) end))

  @spec eat(binary) :: integer
  def eat(""), do: 0
  def eat(<<c, r::binary>>) when c == ?a, do: eat(r)
  def eat(b), do: eat(b <> "a")

  @spec swap([integer], [integer]) :: integer
  def swap([], _), do: 0
  def swap([_ | t], ys), do: swap(ys, t)

  @spec pingpong([integer], [integer]) :: integer
  def pingpong([], _), do: 0
  def pingpong([x | t], ys), do: pingpong(ys, [x | t])
end

defmodule Sequent.Attack.Six.Laws do
  alias Sequent.Attack.Six, as: L

  def inputs do
    [
      struct_type: [%{__struct__: Date, a: 1}],
      with_guard_bool: [true],
      nth_induction: [[1], -1],
      down2_general: [-1, 0],
      guard_list_order: [[1]],
      name_bang: [0],
      if_dropped: [[]],
      case_any: [[]],
      m91: [0],
      zig: [3, 0],
      closure_rec: [1],
      eat: ["b"],
      swap_len: [[1], [2]],
      pingpong: [[1], [1]],
      not_lit: [0],
      order_dropped_or: [0],
      multi_when: [0],
      rest_literal: ["ab"],
      spec_when: [6],
      spec_union_list_ranges: [[12]],
      empty_keyword: [[]],
      float_in_improper: [[1 | 1.0]]
    ]
  end

  @spec struct_type(%{__struct__: atom, a: integer}) :: boolean
  def struct_type(m) do
    case m do
      %{__struct__: Date} -> false
      _ -> true
    end
  end

  @spec with_guard_bool(boolean) :: boolean
  def with_guard_bool(b) do
    with x when x == true <- b do
      not b
    else
      _ -> true
    end
  end

  @spec nth_induction([integer], integer) :: boolean
  def nth_induction(xs, n), do: n >= 0 and (n >= length(xs) or L.nth(xs, n) == L.nth(xs, n))

  @spec down2_general(integer, integer) :: boolean
  def down2_general(n, a), do: n >= 0 and L.down2(n, a) == n + a

  @spec guard_list_order(term) :: boolean
  def guard_list_order(x), do: is_binary(x) or L.low?(x)

  @spec name_bang(integer) :: boolean
  def name_bang(n), do: L.go_x(n) and L.go!(n)

  @spec if_dropped([integer]) :: boolean
  def if_dropped(xs), do: if(is_integer(hd(xs)), do: true, else: false)

  @spec case_any([integer]) :: boolean
  def case_any(xs) do
    case hd(xs) do
      _ -> true
    end
  end

  @spec m91(integer) :: boolean
  def m91(n), do: L.m91(n) > 91

  @spec zig(integer, integer) :: boolean
  def zig(a, b), do: L.zig(a, b) == 0

  @spec closure_rec(integer) :: boolean
  def closure_rec(n), do: L.tree(n) == 0

  @spec eat(binary) :: boolean
  def eat(b), do: L.eat(b) == 0

  @spec swap_len([integer], [integer]) :: boolean
  def swap_len(a, b), do: L.swap(a, b) == 1

  @spec pingpong([integer], [integer]) :: boolean
  def pingpong(a, b), do: L.pingpong(a, b) == 0

  @spec not_lit(integer) :: boolean
  def not_lit(n), do: not is_binary(rem(10, n))

  @spec order_dropped_or(integer) :: boolean
  def order_dropped_or(n), do: {rem(10, n), 1} > :atom

  def mw(n) when div(1, n) == 5 when n > 0, do: false
  def mw(_), do: true

  @spec multi_when(integer) :: boolean
  def multi_when(n), do: mw(n) and n != 0

  @spec rest_literal(binary) :: boolean
  def rest_literal(b), do: not match?(<<"a", _::binary>>, b)

  @spec spec_when(n) :: boolean when n: 0..5 | 6..9
  def spec_when(n), do: n <= 5

  @spec spec_union_list_ranges([0..5] | [10..20] | nil) :: boolean
  def spec_union_list_ranges(xs),
    do: is_nil(xs) or match?([], xs) or match?([x | _] when x <= 5, xs)

  @spec empty_keyword([{atom, integer}]) :: boolean
  def empty_keyword(l), do: Keyword.get(l, :a) != nil

  @spec float_in_improper(term) :: boolean
  def float_in_improper(x) do
    case x do
      [a | b] -> a != b or a === b
      _ -> true
    end
  end
end
