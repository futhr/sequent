defmodule Sequent.Test.Required do
  @moduledoc """
  Functions with `@requires` and those that call them.

  `true_` claims hold and have to be proved. `false_` ones do not, or break a `@requires` on the way, and must never be.
  """

  use Sequent, check: :contracts

  @requires divisor != 0
  @spec share(integer(), integer()) :: integer()
  def share(amount, divisor), do: div(amount, divisor)

  @spec true_half(integer()) :: integer()
  def true_half(amount), do: share(amount, 2)

  @spec false_part(integer(), integer()) :: integer()
  def false_part(amount, divisor), do: share(amount, divisor)

  @spec true_checked(integer(), integer()) :: integer()
  def true_checked(_, 0), do: 0
  def true_checked(amount, divisor), do: share(amount, divisor)

  # Nothing raises here when the condition is broken, so only the contract says that it is wrong.
  @requires amount >= 0
  @spec pay(integer()) :: integer()
  def pay(amount), do: amount + 1

  @spec false_pay(integer()) :: integer()
  def false_pay(amount), do: pay(amount)

  # A broken contract is not an error that can be rescued: the call goes on with what it got.
  @spec false_rescued(integer()) :: non_neg_integer()
  def false_rescued(amount) do
    pay(amount)
  rescue
    _ -> 0
  end

  law false_rescued_is_positive(amount :: integer()), do: false_rescued(amount) >= 0
  law true_pay(amount :: non_neg_integer()), do: pay(amount) > 0
  law false_pay_anything(amount :: integer()), do: pay(amount) == amount + 1

  # The condition has to hold for each call that the function makes to itself.
  @requires n >= 0
  @spec true_count(integer()) :: integer()
  def true_count(0), do: 0
  def true_count(n), do: true_count(n - 1)

  @requires n >= 0
  @spec false_count(integer()) :: integer()
  def false_count(0), do: 0
  def false_count(n), do: false_count(n - 2)

  @requires n > 0
  @ensures result > n
  @spec true_twice(integer()) :: integer()
  def true_twice(n), do: 2 * n

  @ensures result > n
  @spec false_twice(integer()) :: integer()
  def false_twice(n), do: 2 * n

  # -- What one branch knows and another does not ------------------------------------------------

  @requires list != []
  @spec last([integer()]) :: integer()
  def last(list)
  def last([]), do: :none
  def last([one]), do: one
  def last([_ | rest]), do: last(rest)

  @spec true_last([integer()]) :: integer()
  def true_last(list), do: if(list != [], do: last(list), else: 0)

  # What is promised in the first branch says nothing about the second one.
  @spec false_both([integer()]) :: integer()
  def false_both(list), do: if(list != [], do: last(list), else: last(list))

  @spec false_later([integer()]) :: integer()
  def false_later(list) do
    found = if list != [], do: last(list), else: 0
    if list != [], do: found, else: last(list)
  end

  # -- One contract that leans on another --------------------------------------------------------

  @ensures result >= 0 and result >= n
  @spec true_size(integer()) :: integer()
  def true_size(n), do: if(n < 0, do: count(0, -n), else: count(0, n))

  @requires left >= 0
  @ensures result == sum + left
  @spec count(integer(), integer()) :: integer()
  def count(sum, left)
  def count(sum, 0), do: sum
  def count(sum, left), do: count(sum + 1, left - 1)

  # A contract that calls its own function says nothing about it.
  @ensures itself(n) == 0 and result == 0
  @spec itself(integer()) :: integer()
  def itself(n), do: n

  # Two contracts that lean on each other support nothing.
  @ensures one_way(n) == result and other_way(n) == 0
  @spec one_way(integer()) :: integer()
  def one_way(n), do: n

  @ensures one_way(n) == 0 and result == 0
  @spec other_way(integer()) :: integer()
  def other_way(n), do: n

  # -- Conditions that nothing passes ------------------------------------------------------------

  @requires n > 0 and n < 0
  @ensures result == 7
  @spec false_nothing(integer()) :: integer()
  def false_nothing(n), do: n

  law false_nothing_passes(n :: integer()), requires: n > 3 and n < 4, do: n == 7

  # It raises, so it is never `true`.
  law false_condition_raises(n :: integer()), requires: div(1, 0) == n, do: n == 7

  # What "sorted" means is a function that calls itself. For the rest of a list it has to be looked at once more.
  defghost sorted?([]), do: true
  defghost sorted?([_]), do: true
  defghost sorted?([a, b | rest]), do: a <= b and sorted?([b | rest])

  @requires sorted?(list)
  @ensures sorted?(result)
  @spec true_insert([integer()], integer()) :: [integer()]
  def true_insert(list, x)
  def true_insert([], x), do: [x]
  def true_insert([y | rest], x) when x <= y, do: [x, y | rest]
  def true_insert([y | rest], x), do: [y | true_insert(rest, x)]

  @requires Enum.all?(list, &(&1 > 0))
  @spec true_all([integer()]) :: integer()
  def true_all(list)
  def true_all([]), do: 0
  def true_all([x | rest]), do: x + true_all(rest)

  # The first two change places, and then the list is not sorted any more.
  @requires sorted?(list)
  @spec false_swapped([integer()]) :: integer() | nil
  def false_swapped(list)
  def false_swapped([]), do: nil
  def false_swapped([x]), do: x
  def false_swapped([a, b | rest]), do: false_swapped([b, a | rest])

  # The list stays sorted, and gets longer all the time.
  @requires sorted?(list)
  @spec false_longer([integer()]) :: integer() | nil
  def false_longer(list)
  def false_longer([]), do: nil
  def false_longer([x | rest]), do: false_longer([x, x | rest])

  # The rest is sorted, but with this in front it does not have to be.
  @requires sorted?(list)
  @spec false_in_front([integer()], integer()) :: integer()
  def false_in_front(list, x)
  def false_in_front([], x), do: x
  def false_in_front([_ | rest], x), do: true_length([x | rest])

  @requires sorted?(list)
  @spec true_length([integer()]) :: non_neg_integer()
  def true_length(list), do: length(list)
end
