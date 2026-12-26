defmodule Sequent.Attack.Five do
  @spec walk([integer], integer) :: integer
  def walk(xs, n), do: if(n == 0, do: 0, else: walk(tl(xs), n))

  @spec digits(integer, integer) :: integer
  def digits(n, 0), do: 1 + digits(div(n, 0), 0)
  def digits(n, k), do: n + k

  @spec chk(integer) :: :ok
  def chk(n) when n > 0, do: :ok

  @spec down2(non_neg_integer, integer) :: integer
  def down2(0, a), do: a
  def down2(n, a), do: down2(n - 1, a + 1)

  @spec fact(non_neg_integer) :: pos_integer
  def fact(0), do: 1
  def fact(n), do: n * fact(n - 1)

  @spec rep(0..100, integer) :: [integer]
  def rep(0, _), do: []
  def rep(n, x), do: [x | rep(n - 1, x)]

  @spec len2([integer]) :: integer
  def len2([]), do: 0
  def len2([_ | t]), do: 1 + len2(t)

  @spec interleave([integer], [integer]) :: [integer]
  def interleave([], ys), do: ys
  def interleave([x | xs], ys), do: [x | interleave(ys, xs)]

  @spec ins([integer], integer) :: [integer]
  def ins([], x), do: [x]
  def ins([h | t], x) when x < h, do: [x, h | t]
  def ins([h | t], x), do: [h | ins(t, x)]

  @spec tag(integer) :: {:ok, integer} | {:error, atom}
  def tag(n) when n > 100, do: {:error, :big}
  def tag(n), do: {:ok, n}
end

defmodule Sequent.Attack.Five.Laws do
  alias Sequent.Attack.Five, as: L

  def inputs do
    [
      raising_arg_induction: [[], 1],
      raising_arg_base: [500],
      double_false: [true],
      cmp_branch: [nil, 0],
      tl_of_empty: [[1]],
      empty_map_key: [0],
      fold_in_closure: [[0]],
      length_never: [1],
      down2_neg: [-1],
      fact_neg: [0],
      rep_range: [101],
      match_shadow: [2, 1],
      interleave: [[1], [2]],
      ins_last: [[1], 0],
      tag: [101],
      len2: [[1]],
      union_eq: [101],
      eq_guard_float: [1.0],
      le_ge_term: [1.0, 1],
      uniq_len: [[1, 1]],
      filter_neg: [[1]],
      sum_by: [[1]],
      atom_true: [true],
      struct_guard: [%{a: 1.0}],
      kw_nil: [[a: nil]],
      erl_elem: [1],
      default_strict: [[], [1]],
      two_lets: [3],
      nested_case: [2],
      nested_reduce: [[1], [2]],
      captured: [[1], 2],
      ws_rest: ["ab"],
      shadow_fn: [[1], 1]
    ]
  end

  @spec raising_arg_induction([integer], integer) :: boolean
  def raising_arg_induction(xs, n), do: n == 0 and L.walk(xs, n) == 0

  @spec raising_arg_base(integer) :: boolean
  def raising_arg_base(n), do: if(n > 1000, do: L.digits(n, 0) == 7, else: n < 100)

  @spec double_false(boolean) :: boolean
  def double_false(b) do
    case b do
      false -> true
      false -> true
      true -> false
    end
  end

  @spec cmp_branch(nil | binary, integer) :: boolean
  def cmp_branch(x, n), do: x > div(10, n)

  @spec tl_of_empty([integer]) :: boolean
  def tl_of_empty(xs), do: tl([]) ++ xs == xs

  @spec empty_map_key(integer) :: boolean
  def empty_map_key(n), do: Map.get(%{}, div(10, n), 0) == 0

  @spec fold_in_closure([integer]) :: boolean
  def fold_in_closure(xs), do: Enum.all?(xs, fn x -> is_integer(div(10, x)) end)

  @spec length_never(integer) :: boolean
  def length_never(_), do: length(tl([])) == 0

  @spec down2_neg(integer) :: boolean
  def down2_neg(n), do: n >= 0 and L.down2(n, 0) == L.down2(n, 0)

  @spec fact_neg(non_neg_integer) :: boolean
  def fact_neg(n), do: n * L.fact(n - 1) <= L.fact(n) or n > 0

  @spec rep_range(integer) :: boolean
  def rep_range(n), do: n < 0 or n > 200 or length(L.rep(n, 1)) <= 100

  @spec match_shadow(integer, integer) :: boolean
  def match_shadow(a, b) do
    {a, b} = {b, a}
    a >= b
  end

  @spec interleave([integer], [integer]) :: boolean
  def interleave(xs, ys), do: L.interleave(xs, ys) == L.interleave(ys, xs)

  @spec ins_last([integer], integer) :: boolean
  def ins_last(xs, x), do: L.ins(xs, x) == xs ++ [x]

  @spec tag(integer) :: boolean
  def tag(n), do: match?({:ok, _}, L.tag(n))

  @spec len2([integer]) :: boolean
  def len2(xs), do: L.len2(xs) == 0

  @spec union_eq(integer) :: boolean
  def union_eq(n), do: L.tag(n) == {:ok, n}

  @spec eq_guard_float(term) :: boolean
  def eq_guard_float(x) when is_integer(x), do: true
  def eq_guard_float(x) when x == 1, do: false
  def eq_guard_float(_), do: true

  @spec le_ge_term(term, term) :: boolean
  def le_ge_term(a, b), do: {a, b} != {b, a} or a === b

  @spec uniq_len([integer]) :: boolean
  def uniq_len(xs), do: length(Enum.uniq(xs)) == length(xs)

  @spec filter_neg([integer]) :: boolean
  def filter_neg(xs), do: Enum.filter(xs, fn x -> x > 0 end) == Enum.reject(xs, fn x -> x > 0 end)

  @spec sum_by([integer]) :: boolean
  def sum_by(xs), do: Enum.sum_by(xs, fn x -> x * 2 end) == Enum.sum(xs)

  @spec atom_true(atom) :: boolean
  def atom_true(a), do: not is_boolean(a)

  @spec struct_guard(%{a: term}) :: boolean
  def struct_guard(m), do: m.a != 1 or m.a === 1

  @spec kw_nil([{atom, integer | nil}]) :: boolean
  def kw_nil(l), do: Keyword.get(l, :a, 0) != nil

  @spec erl_elem(integer) :: boolean
  def erl_elem(n), do: :erlang.elem({n, 1}, 0) == n

  def second(_, b), do: b

  @spec default_strict([integer], [integer]) :: boolean
  def default_strict(xs, ys), do: second(hd(xs), ys) == ys

  @spec two_lets(integer) :: boolean
  def two_lets(n) do
    a = n + 1
    b = a * 2
    a = b - a
    a == n
  end

  @spec nested_case(integer) :: boolean
  def nested_case(n) do
    case n + 1 do
      x -> case(n + 2, do: (y -> case(n + 1, do: (z -> z + x == 2 * y))))
    end
  end

  @spec nested_reduce([integer], [integer]) :: boolean
  def nested_reduce(xs, ys),
    do: Enum.reduce(xs, 0, fn x, a -> a + Enum.reduce(ys, 0, fn y, b -> b + y - x end) end) == 0

  @spec captured([integer], integer) :: boolean
  def captured(xs, k), do: Enum.map(xs, fn x -> x + k end) == Enum.map(xs, fn x -> x + k - 1 end)

  @spec ws_rest(binary) :: boolean
  def ws_rest(b) do
    case b do
      <<_, r::binary>> -> r != "b"
      _ -> true
    end
  end

  @spec shadow_fn([integer], integer) :: boolean
  def shadow_fn(xs, x), do: Enum.map(xs, fn x -> x end) == Enum.map(xs, fn _ -> x end) and x != 1
end
