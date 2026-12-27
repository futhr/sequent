defmodule Sequent.Test.Display do
  @moduledoc """
  Two visitors press a button that has room for one more count.

  A visitor reads the display and then presses. The display can use its
  current count or apply the increment the visitor saw was available.
  """

  use Sequent, check: :contracts

  @type method :: :current | :stale
  @type order :: :serial | :overlap

  @doc "Advances a count up to the display limit."
  @spec bump(non_neg_integer()) :: non_neg_integer()
  def bump(n), do: if(n < 38_017, do: n + 1, else: n)

  @doc "Applies one press to the current count, given an earlier reading."
  @spec press(method(), non_neg_integer(), non_neg_integer()) :: non_neg_integer()
  def press(:current, n, _), do: bump(n)
  def press(:stale, n, seen), do: n + (bump(seen) - seen)

  @doc "Returns both displayed counts. Overlapping visitors read the same initial value."
  @spec visit(method(), order()) :: {non_neg_integer(), non_neg_integer()}
  def visit(method, order) do
    start = 38_016
    first = press(method, start, start)
    seen = if order == :overlap, do: start, else: first
    {first, press(method, first, seen)}
  end

  law increment(n :: 0..38_017) do
    bump(n) == if(n == 38_017, do: n, else: n + 1)
  end

  law current_count(n :: 0..38_017, seen :: 0..38_017) do
    seen > n or press(:current, n, seen) == bump(n)
  end

  law old_count(n :: 0..38_017, seen :: 0..38_017) do
    seen > n or press(:stale, n, seen) == bump(n)
  end

  law current_visits(order :: :serial | :overlap) do
    visit(:current, order) == {38_017, 38_017}
  end

  law stale_visits(order :: :serial | :overlap) do
    visit(:stale, order) == {38_017, 38_017}
  end
end
