defmodule Sequent.Test.BrokenLaws do
  @moduledoc """
  Laws and contracts that random runs have to refute, or that must not be refuted although something goes wrong.

  Each law whose name starts with `false_` has to come back with a real call.
  """

  use Sequent

  # A law says what is true, and not what is fast.
  # credo:disable-for-this-file Credo.Check.Refactor.AppendSingleItem

  law false_order(a :: list(), b :: list()), do: a ++ b == b ++ a
  law false_late(a :: [integer()]), do: length(a) < 7
  law false_raises(n :: integer()), do: div(10, n) <= 10
  law false_not_a_boolean(n :: integer()), do: n && 4
  law false_private(n :: integer()), do: double(n) != 10
  law false_required(n :: integer()), requires: n > 20, do: n < 25
  law false_equal(a :: term(), b :: term()), do: a != b
  law false_loose(a :: number(), b :: number()), do: implies(a == b, a === b)
  law false_function(a :: list(), f :: (term() -> term())), do: Enum.map(a, f) == a
  law false_test(a :: list(), f :: (term() -> boolean())), do: Enum.filter(a, f) == a

  defghost double(n), do: 2 * n

  @ensures result > n
  @spec false_ensures(integer()) :: integer()
  def false_ensures(n), do: 2 * n

  @requires n > 0
  @ensures result > n
  @spec true_ensures(integer()) :: integer()
  def true_ensures(n), do: 2 * n

  # What it does outside of its `@requires` is not its fault.
  @requires n != 0
  @spec true_part(integer()) :: integer()
  def true_part(n), do: div(10, n)

  # Breaks the `@spec`, but only behind the condition.
  @requires n > 100
  @spec false_part(integer()) :: neg_integer()
  def false_part(n), do: n

  @requires n > 0 and n < 0
  @ensures result == 7
  @spec nothing_passes(integer()) :: integer()
  def nothing_passes(n), do: n

  # Reading the environment is an effect, so this is not run and not proved.
  law effect(name :: String.t()), do: is_binary(System.get_env(name))

  # It is wrong, and it is trusted all the same. Runs still happen.
  @trusted "to see that runs still happen"
  @ensures result == n
  @spec trusted_wrongly(integer()) :: integer()
  def trusted_wrongly(n), do: abs(n)

  @trusted "the engine cannot know this"
  @ensures result >= 0
  @spec trusted(integer()) :: integer()
  def trusted(n), do: rem(:erlang.phash2(n), 7)
end
