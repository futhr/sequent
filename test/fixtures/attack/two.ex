defmodule Sequent.Attack.Two do
  defmodule S do
    @moduledoc false
    defstruct a: 0
    @type t :: %__MODULE__{a: integer}
  end

  @spec grow(integer) :: integer
  def grow(n), do: grow(n) + 1

  @spec boom(integer) :: integer
  def boom(n), do: 1 + boom(div(n, 0))

  @spec down(non_neg_integer) :: integer
  def down(0), do: 0
  def down(n), do: down(n - 1)

  @spec chk(integer) :: :ok
  def chk(n) when n > 0, do: :ok

  @spec wi([integer]) :: [integer] | [binary]
  def wi(xs), do: xs

  @spec wb([binary]) :: [integer] | [binary]
  def wb(xs), do: xs

  @spec big({:ok, integer} | nil) :: boolean
  def big(x) when x > {:ok, 5}, do: false
  def big(_), do: true

  @spec top(integer | nil) :: boolean
  def top(x) when max(x, 0) == x and x == nil, do: false
  def top(_), do: true

  @spec plus(term) :: boolean
  def plus(x) when is_integer(x), do: true
  def plus(x) when x + 1 > 5, do: false
  def plus(_), do: true

  @spec last_a(binary) :: boolean
  def last_a(b) when binary_part(b, 1, -1) == "a", do: false
  def last_a(_), do: true

  @spec id(atom) :: atom
  def id(a), do: a
end

defmodule Sequent.Attack.Two.Laws do
  alias Sequent.Attack.Two, as: L

  def inputs do
    [
      guard_bool: [true],
      atom_hash: [:group_state_value],
      closure_hash: [[1]],
      kw_hash: [[opt289: 1]],
      inv_hash: [[1], [6]],
      utf16: [1],
      member_strict: [1, []],
      contradiction: [5000],
      overlap_lists: [[], []],
      atom_or_bool: [true],
      guard_tuple_order: [{:ok, 6}],
      guard_max: [nil],
      guard_plus_float: [6.0],
      guard_binary_part: ["a"],
      struct_var: [%Sequent.Attack.Two.S{a: 1}],
      struct_key: [%Sequent.Attack.Two.S{a: 1}],
      map_pin_key: [%{a: 1}, :a],
      or_strict: [0],
      and_strict: [0],
      hd_map_lit: [[]],
      has_key_eager: [0],
      down_zero: [-1],
      loop_equal: [1],
      loop_unused: [1],
      loop_or: [1],
      match_q_pin: ["a", "a"],
      for_pin: [1, [1]],
      san_clash: [:"a-b"],
      int_and_atom_lists: [[1], [:a]],
      atom_int_union: [1],
      neg_16: [<<255, 255>>],
      arg_repeat_16: [2, <<0, 1>>],
      lit_as_atom: [0],
      map_lit_two_vars: [1, 1],
      list_pin: [[1], 1],
      bits_pattern: [<<1, 1::1>>],
      union_rec_ranges: [%{a: 12}],
      is_atom_dropped: [0],
      div_or_infinity: [[]]
    ]
  end

  @spec guard_bool(boolean) :: boolean
  def guard_bool(b) do
    case b do
      x when x == true -> not b
      _ -> true
    end
  end

  @spec atom_hash(atom) :: boolean
  def atom_hash(a), do: a != :group_state_value or a == :group_value_state

  @spec closure_hash([integer]) :: boolean
  def closure_hash(xs),
    do: Enum.map(xs, fn x -> x + 1 end) == Enum.map(xs, fn x -> x + 1_791_378 end)

  @spec kw_hash([{atom, integer}]) :: boolean
  def kw_hash(l), do: Keyword.get(l, :opt289, 0) == Keyword.get(l, :opt356, 0)

  @spec inv_hash([0..5], [0..657_507]) :: boolean
  def inv_hash(xs, ys), do: length(xs) >= 0 and Enum.all?(ys, fn y -> y <= 5 end)

  @spec utf16(integer) :: boolean
  def utf16(_), do: <<"ab"::utf16>> == "ab"

  @spec member_strict(integer, [integer]) :: boolean
  def member_strict(n, xs), do: n in [n, hd(xs)]

  @spec contradiction(integer) :: boolean
  def contradiction(n), do: if(n > 1_000_000, do: L.boom(n) == 0, else: n < 1000)

  @spec overlap_lists([integer], [binary]) :: boolean
  def overlap_lists(xs, ys), do: L.wi(xs) != L.wb(ys)

  @spec atom_or_bool(atom | boolean) :: boolean
  def atom_or_bool(x), do: not (is_boolean(x) and x == true)

  @spec guard_tuple_order({:ok, integer} | nil) :: boolean
  def guard_tuple_order(x), do: L.big(x)

  @spec guard_max(integer | nil) :: boolean
  def guard_max(x), do: L.top(x)

  @spec guard_plus_float(term) :: boolean
  def guard_plus_float(x), do: L.plus(x)

  @spec guard_binary_part(binary) :: boolean
  def guard_binary_part(b), do: L.last_a(b)

  @spec struct_var(L.S.t()) :: boolean
  def struct_var(s) do
    case s do
      %_{} -> false
      _ -> true
    end
  end

  @spec struct_key(%L.S{a: integer}) :: boolean
  def struct_key(s) do
    case s do
      %{__struct__: _} -> false
      _ -> true
    end
  end

  @spec map_pin_key(%{a: integer}, atom) :: boolean
  def map_pin_key(m, k) do
    case m do
      %{^k => _} -> false
      _ -> true
    end
  end

  @spec or_strict(integer) :: boolean
  def or_strict(n), do: :erlang.or(n == 0, div(10, n) <= 10)

  @spec and_strict(integer) :: boolean
  def and_strict(n), do: not :erlang.and(n != 0, div(10, n) > 10)

  @spec hd_map_lit([integer]) :: boolean
  def hd_map_lit(xs), do: hd(Enum.map(xs, fn _ -> :ok end)) == :ok

  @spec has_key_eager(integer) :: boolean
  def has_key_eager(n), do: Map.has_key?(%{1 => div(10, n)}, 1)

  @spec down_zero(integer) :: boolean
  def down_zero(n), do: L.down(n) == 0

  @spec loop_equal(integer) :: boolean
  def loop_equal(n), do: L.grow(n) == L.grow(n)

  @spec loop_unused(integer) :: boolean
  def loop_unused(n) do
    _ = L.grow(n)
    true
  end

  @spec loop_or(integer) :: boolean
  def loop_or(n), do: L.grow(n) == 1 or true

  @spec match_q_pin(binary, binary) :: boolean
  def match_q_pin(a, b), do: not match?(^a, b)

  @spec for_pin(integer, [integer]) :: boolean
  def for_pin(a, xs), do: for(^a <- xs, do: a) == []

  @spec san_clash(:"a-b" | :a_b) :: boolean
  def san_clash(x), do: x == :a_b

  @spec int_and_atom_lists([integer], [atom]) :: boolean
  def int_and_atom_lists(xs, ys), do: xs == [] or ys == []

  @spec atom_int_union(atom | integer) :: boolean
  def atom_int_union(x), do: is_atom(x)

  @spec neg_16(binary) :: boolean
  def neg_16(b) do
    case b do
      <<-1::16>> -> true
      <<255, 255>> -> false
      _ -> true
    end
  end

  def rep(n, <<n::16>>), do: true
  def rep(_, <<_, _>>), do: false
  def rep(_, _), do: true

  @spec arg_repeat_16(integer, binary) :: boolean
  def arg_repeat_16(n, b), do: rep(n, b)

  @spec lit_as_atom(integer) :: boolean
  def lit_as_atom(n), do: L.id(L.chk(n)) == :ok

  @spec map_lit_two_vars(integer, integer) :: boolean
  def map_lit_two_vars(a, b), do: Map.fetch!(%{a => 1, b => 2}, a) == 1

  @spec list_pin([integer], integer) :: boolean
  def list_pin(xs, a) do
    case xs do
      [^a | _] -> false
      _ -> true
    end
  end

  @spec bits_pattern(term) :: boolean
  def bits_pattern(x) do
    case x do
      <<_, _::bitstring>> -> is_binary(x)
      _ -> true
    end
  end

  @spec union_rec_ranges(%{a: 0..5} | %{a: 10..20} | nil) :: boolean
  def union_rec_ranges(x) do
    case x do
      nil -> true
      %{a: n} -> n <= 5
    end
  end

  @spec is_atom_dropped(integer) :: boolean
  def is_atom_dropped(n), do: is_atom(L.chk(n))

  @spec div_or_infinity([integer]) :: boolean
  def div_or_infinity(xs), do: hd(xs) < :infinity
end
