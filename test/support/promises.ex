defmodule Sequent.Test.Promises do
  @moduledoc """
  Functions with `@ensures`, alone and several of them.

  What is written above a `false_` function has a mistake in one of its lines, and that line must never count as proved.
  """

  use Sequent, check: :contracts

  # The mistake comes first, so it is lost when only the last line is looked at.
  @ensures result > n
  @ensures result >= n
  @spec false_first(integer()) :: integer()
  def false_first(n), do: n

  @ensures result >= n
  @ensures result > n
  @spec false_last(integer()) :: integer()
  def false_last(n), do: n

  # This one leans on the line that does not hold.
  @ensures result > n
  @spec false_leans(integer()) :: integer()
  def false_leans(n), do: false_first(n)

  @ensures result >= n
  @ensures result - n == 1
  @spec true_both(integer()) :: integer()
  def true_both(n), do: n + 1

  # `Enum.sum/1` goes through the result. That this is a list comes from the `@spec`, and it applies because of the
  # condition.
  @requires limit >= 0
  @ensures Enum.sum(result) <= limit
  @spec true_pick([pos_integer()], integer()) :: [pos_integer()]
  def true_pick(weights, limit)
  def true_pick([], _), do: []

  def true_pick([weight | rest], limit) when weight <= limit,
    do: [weight | true_pick(rest, limit - weight)]

  def true_pick([_ | rest], limit), do: true_pick(rest, limit)

  # The same through another function, which has a contract of its own.
  @requires people > 0
  @ensures Enum.sum(result) == cents
  @spec true_split(non_neg_integer(), pos_integer()) :: [non_neg_integer()]
  def true_split(cents, people), do: shares(cents, people, [])

  @requires people > 0
  @ensures Enum.sum(result) == cents + Enum.sum(done)
  @spec shares(non_neg_integer(), integer(), [non_neg_integer()]) :: [non_neg_integer()]
  def shares(cents, people, done)
  def shares(cents, 1, done), do: [cents | done]

  def shares(cents, people, done) do
    share = div(cents, people)
    shares(cents - share, people - 1, [share | done])
  end
end
