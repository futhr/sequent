defmodule Sequent.Test.Theory do
  @moduledoc """
  Laws that need to know how functions go together.

  Names say what is expected, as in `Sequent.Test.Inductions`: `true_` laws have to be proved, `false_` laws never. No law of
  this module says anything about how `join/2` and `turn/1` go together other than what it claims. That has to be found.
  """

  use Sequent

  @spec join([a], [a]) :: [a] when a: var
  def join([], b), do: b
  def join([x | a], b), do: [x | join(a, b)]

  @spec turn([a]) :: [a] when a: var
  def turn([]), do: []
  def turn([x | a]), do: join(turn(a), [x])

  # `turn(join(b, [x])) == [x | turn(b)]` is needed on the way.
  law true_turn_twice(a :: list()), do: turn(turn(a)) == a
  law false_turn_once(a :: list()), do: turn(a) == a
  law false_turn_three_times(a :: list()), do: turn(turn(turn(a))) == a

  law true_turn_joined(a :: list(), b :: list()), do: turn(join(a, b)) == join(turn(b), turn(a))
  law false_turn_joined(a :: list(), b :: list()), do: turn(join(a, b)) == join(turn(a), turn(b))

  @spec size([term()]) :: non_neg_integer()
  def size([]), do: 0
  def size([_ | a]), do: 1 + size(a)

  law true_turn_keeps_size(a :: list()), do: size(turn(a)) == size(a)
  law false_turn_adds_one(a :: list()), do: size(turn(a)) == size(a) + 1
  law true_sizes_swapped(a :: list(), b :: list()), do: size(join(a, b)) == size(join(b, a))
  law false_lists_swapped(a :: list(), b :: list()), do: join(a, b) == join(b, a)
  law false_turn_drops_one(a :: list()), do: size(turn(a)) < size(a)

  # -- An equation that only looks right ---------------------------------------------------------

  # It is zero for all numbers that are tried, so `late(n) == 0` is found, and it is wrong.
  @spec late(non_neg_integer()) :: 0 | 1
  def late(0), do: 0
  def late(n) when n > 1_000_000, do: 1
  def late(n), do: late(n - 1)

  law false_late(n :: non_neg_integer()), do: late(n) == 0
  law false_late_twice(n :: non_neg_integer()), do: late(n) + late(n) == 0
  law true_late(n :: non_neg_integer()), do: late(n) < 2

  # -- A `@spec` for the types at hand -----------------------------------------------------------

  @spec total([integer()]) :: integer()
  def total([]), do: 0
  def total([n | a]) when is_integer(n), do: n + total(a)

  # That a list of integers comes out is not in the `@spec`. It is true for the first one.
  @spec joined([term()], [term()]) :: [term()]
  def joined([], b), do: b
  def joined([x | a], b), do: [x | joined(a, b)]

  @spec padded([term()], [term()]) :: [term()]
  def padded([], b), do: [:end | b]
  def padded([x | a], b), do: [x | padded(a, b)]

  @spec wrapped([a]) :: [a] when a: var
  def wrapped([]), do: []
  def wrapped([x | a]), do: [hidden(x) | wrapped(a)]

  @spec hidden(term()) :: term()
  defp hidden(x), do: {x}

  law true_total_joined(a :: [integer()], b :: [integer()]), do: is_integer(total(joined(a, b)))
  law false_total_padded(a :: [integer()], b :: [integer()]), do: is_integer(total(padded(a, b)))

  law false_total_wrapped(a :: [integer()]), do: is_integer(total(wrapped(a)))

  # The second list has other elements than the first.
  law false_total_mixed(a :: [integer()], b :: [atom()]), do: is_integer(total(joined(a, b)))

  # -- A `@spec` that is wrong -------------------------------------------------------------------

  # Both give -1 for a number below zero.
  @spec counted(integer()) :: non_neg_integer()
  def counted(0), do: 0
  def counted(n) when n < 0, do: -1
  def counted(n), do: 1 + counted(n - 1)

  @spec doubled(integer()) :: non_neg_integer()
  def doubled(0), do: 0
  def doubled(n) when n < 0, do: -1
  def doubled(n), do: 1 + 2 * doubled(n - 1)

  # Both laws hold. The proof of the first does not need the `@spec`, and that of the second does.
  law true_counted(n :: non_neg_integer()), do: counted(n) == n
  law leans_on_wrong_spec(n :: non_neg_integer()), do: rem(doubled(n), 3) >= 0

  # -- Data that contains itself -----------------------------------------------------------------

  @type tree :: :leaf | {tree(), integer(), tree()}

  @spec mirror(tree()) :: tree()
  def mirror(:leaf), do: :leaf
  def mirror({left, n, right}), do: {mirror(right), n, mirror(left)}

  @spec flat(tree()) :: [integer()]
  def flat(:leaf), do: []
  def flat({left, n, right}), do: join(flat(left), [n | flat(right)])

  # No value of this type is without parts.
  @type expression :: {:number, integer()} | {:sum, expression(), expression()}

  @spec value(expression()) :: integer()
  def value({:number, n}), do: n
  def value({:sum, a, b}), do: value(a) + value(b)

  law true_sum_swapped(a :: expression(), b :: expression()) do
    value({:sum, a, b}) == value({:sum, b, a})
  end

  law false_sum_dropped(a :: expression(), b :: expression()), do: value({:sum, a, b}) == value(a)

  law true_mirror_twice(tree :: tree()), do: mirror(mirror(tree)) == tree

  # True, and not proved yet: two calls that split a tree hide the lists that they build from each other.
  law open_mirror_flat(tree :: tree()), do: flat(mirror(tree)) == turn(flat(tree))
  law false_mirror_flat(tree :: tree()), do: flat(mirror(tree)) == flat(tree)
end
