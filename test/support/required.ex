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
end
