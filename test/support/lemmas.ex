defmodule Sequent.Test.Lemmas do
  @moduledoc """
  Laws that use other laws.

  `true_` laws have to be proved. `open_` laws hold and stay open without the one that they could use. `false_` laws must
  never be proved, whatever they use.
  """

  use Sequent

  @spec insert(integer(), [integer()]) :: [integer()]
  def insert(x, []), do: [x]
  def insert(x, [y | rest]) when x <= y, do: [x, y | rest]
  def insert(x, [y | rest]), do: [y | insert(x, rest)]

  @spec sort([integer()]) :: [integer()]
  def sort([]), do: []
  def sort([x | rest]), do: insert(x, sort(rest))

  @spec sorted?([integer()]) :: boolean()
  def sorted?([x, y | rest]), do: x <= y and sorted?([y | rest])
  def sorted?(_), do: true

  # The order in the file does not matter.
  law true_sort_sorts(xs :: [integer()]), uses: [:true_insert_keeps_order] do
    sorted?(sort(xs))
  end

  law true_insert_keeps_order(x :: integer(), xs :: [integer()]), requires: sorted?(xs) do
    sorted?(insert(x, xs))
  end

  law open_sort_sorts(xs :: [integer()]), do: sorted?(sort(xs))

  # What the used law asks for is not known here, and it is not true.
  law false_without_condition(x :: integer(), xs :: [integer()]),
    uses: [:true_insert_keeps_order] do
    sorted?(insert(x, xs))
  end

  # A law that is wrong. Whatever uses it has to say so.
  law false_insert_drops(x :: integer(), xs :: [integer()]),
    do: length(insert(x, xs)) == length(xs)

  law false_sort_empties(xs :: [integer()]),
    uses: [:false_insert_drops],
    do: sort(xs) == []

  # One that is wrong for numbers that no run hits. It is not known to be wrong, so it is named.
  @spec late(non_neg_integer()) :: 0 | 1
  def late(0), do: 0
  def late(n) when n > 1_000_000_000, do: 1
  def late(n), do: late(div(n, 2))

  law false_late(n :: non_neg_integer()), do: late(n) == 0
  law false_uses_late(n :: non_neg_integer()), uses: [:false_late], do: late(n) + late(n) == 0

  # `a <= b` and `b <= c` have no call with all variables, so there is no place to use it.
  law true_not_usable(a :: integer(), b :: integer()), do: implies(a < b, a <= b)

  law open_with_useless_law(xs :: [integer()]), uses: [:true_not_usable], do: sorted?(sort(xs))
end
