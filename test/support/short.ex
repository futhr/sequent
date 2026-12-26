defmodule Sequent.Test.Short do
  @moduledoc "Claims about loops that no induction here settles, for the tests of `Sequent.Short`."
  use Sequent

  # Adds up from the front, and the total is taken along.
  def total([], sum), do: sum
  def total([x | rest], sum), do: total(rest, sum + x)

  def size([], n), do: n
  def size([_ | rest], n), do: size(rest, n + 1)

  def both([], ys, all), do: Enum.reverse(all, ys)
  def both([x | rest], ys, all), do: both(rest, ys, [x | all])

  def swap([a, b | rest]) when a == b + 7_001, do: swap([b, a | rest])
  def swap([x | rest]), do: [x | swap(rest)]
  def swap([]), do: []

  def down(0, n), do: n
  def down(m, n) when m > 0, do: down(m - 1, n + 1)

  law holds_total(xs :: [integer()]) do
    total(xs, 0) === Enum.sum(xs)
  end

  law holds_both(xs :: [integer()], ys :: [integer()]) do
    both(xs, ys, []) === xs ++ ys
  end

  law holds_not_empty(xs :: [integer(), ...]) do
    size(xs, 0) > 0
  end

  law breaks_at_five(xs :: [integer()]) do
    size(xs, 0) < 5
  end

  law breaks_at_once(xs :: [integer()]) do
    total(xs, 1) === Enum.sum(xs)
  end

  law breaks_for_rare_values(xs :: [integer()]) do
    swap(xs) === xs
  end

  law not_about_lists(n :: non_neg_integer()) do
    down(n, 0) === n
  end
end
