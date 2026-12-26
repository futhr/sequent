defmodule Sequent.Test.Inductions do
  @moduledoc """
  Laws about loops.

  Names say what is expected. `true_` laws hold for every allowed input and have to be proved. `false_` laws fail for some
  input, or do not return for it, and must never be proved. Most of them are the wrong twin of a true one. The others attack
  the induction: a smaller instance that is not smaller, that breaks a condition, or that does not return.
  """

  use Sequent

  # A law says what is true, and not what is fast.
  # credo:disable-for-this-file Credo.Check.Refactor.AppendSingleItem
  # credo:disable-for-this-file Credo.Check.Refactor.FilterFilter
  # credo:disable-for-this-file Credo.Check.Warning.ExpensiveEmptyEnumCheck

  # -- Lists -------------------------------------------------------------------------------------

  law true_append_nothing(a :: list()), do: a ++ [] == a
  law false_append_something(a :: list()), do: a ++ [1] == a

  law true_append_three(a :: list(), b :: list(), c :: list()), do: a ++ b ++ c == (a ++ b) ++ c
  law false_append_two(a :: list(), b :: list()), do: a ++ b == b ++ a

  law true_length_adds_up(a :: list(), b :: list()), do: length(a ++ b) == length(a) + length(b)
  law false_length_adds_up(a :: list(), b :: list()), do: length(a ++ b) > length(a)

  law true_sum_adds_up(a :: [integer()], b :: [integer()]) do
    Enum.sum(a ++ b) == Enum.sum(a) + Enum.sum(b)
  end

  # Floats are not added exactly, so the order matters.
  law false_sum_adds_up_for_floats(a :: [float()], b :: [float()]) do
    Enum.sum(a ++ b) == Enum.sum(a) + Enum.sum(b)
  end

  law true_split(a :: list(), n :: non_neg_integer()) do
    Enum.take(a, n) ++ Enum.drop(a, n) == a
  end

  law false_split(a :: list(), n :: non_neg_integer()) do
    Enum.take(a, n) ++ Enum.drop(a, n + 1) == a
  end

  law true_filter_twice(a :: [integer()]) do
    Enum.filter(Enum.filter(a, &(&1 > 0)), &(&1 > 0)) == Enum.filter(a, &(&1 > 0))
  end

  law false_filter_twice(a :: [integer()]) do
    Enum.filter(Enum.filter(a, &(&1 > 0)), &(&1 > 1)) == Enum.filter(a, &(&1 > 0))
  end

  law true_map_keeps_length(a :: [integer()]), do: length(Enum.map(a, &(&1 + 1))) == length(a)
  law false_map_keeps_list(a :: [integer()]), do: Enum.map(a, &(&1 + 1)) == a

  # -- Functions as arguments --------------------------------------------------------------------

  law true_map_append(a :: list(), b :: list(), f :: (term() -> term())) do
    Enum.map(a ++ b, f) == Enum.map(a, f) ++ Enum.map(b, f)
  end

  law false_map_any(a :: list(), f :: (term() -> term())), do: Enum.map(a, f) == a
  law true_same_twice(x :: term(), f :: (term() -> term())), do: f.(x) === f.(x)
  law true_function_type(x :: term(), f :: (term() -> boolean())), do: f.(x) in [true, false]
  law false_function_type(x :: term(), f :: (term() -> boolean())), do: f.(x)
  law false_function_input(x :: term(), f :: (integer() -> integer())), do: is_integer(f.(x))

  @spec keep([integer()], (integer() -> boolean())) :: [integer()]
  def keep([], _), do: []
  def keep([n | rest], test), do: if(test.(n), do: [n | keep(rest, test)], else: keep(rest, test))

  law true_keep_append(a :: [integer()], b :: [integer()], test :: (integer() -> boolean())) do
    keep(a ++ b, test) == keep(a, test) ++ keep(b, test)
  end

  law false_keep_all(a :: [integer()], test :: (integer() -> boolean())), do: keep(a, test) == a

  # What it calls is not an argument but an element, and could be anything.
  @spec run_all([(-> term())]) :: list()
  def run_all([]), do: []
  def run_all([first | rest]), do: [first.() | run_all(rest)]

  law false_run_all_twice(a :: [(-> term())]), do: run_all(a) == run_all(a)

  # -- Totals ------------------------------------------------------------------------------------

  @spec total([integer()], integer()) :: integer()
  def total([], sum), do: sum
  def total([n | rest], sum), do: total(rest, sum + n)

  law true_total(a :: [integer()], start :: integer()), do: total(a, start) == Enum.sum(a) + start

  law false_total(a :: [integer()], start :: integer()),
    do: total(a, start) == Enum.sum(a) - start

  @spec shares(non_neg_integer(), pos_integer()) :: [non_neg_integer()]
  def shares(amount, 1), do: [amount]

  def shares(amount, people) do
    share = div(amount, people)
    [share | shares(amount - share, people - 1)]
  end

  law true_shares_add_up(amount :: non_neg_integer(), people :: pos_integer()) do
    Enum.sum(shares(amount, people)) == amount
  end

  law true_a_share_for_each(amount :: non_neg_integer(), people :: pos_integer()) do
    length(shares(amount, people)) == people
  end

  @spec lossy(non_neg_integer(), pos_integer()) :: [non_neg_integer()]
  def lossy(_, 0), do: []

  def lossy(amount, people),
    do: [div(amount, people) | lossy(amount - div(amount, people) - 1, people - 1)]

  law false_lossy_shares(amount :: non_neg_integer(), people :: pos_integer()) do
    Enum.sum(lossy(amount, people)) == amount
  end

  # -- Two variables at once ---------------------------------------------------------------------

  @spec larger(non_neg_integer(), non_neg_integer()) :: non_neg_integer()
  def larger(0, b), do: b
  def larger(a, 0), do: a
  def larger(a, b), do: 1 + larger(a - 1, b - 1)

  law true_larger_three(a :: non_neg_integer(), b :: non_neg_integer(), c :: non_neg_integer()) do
    larger(larger(a, b), c) == larger(a, larger(b, c))
  end

  law false_larger(a :: non_neg_integer(), b :: non_neg_integer()), do: larger(a, b) == a

  # -- Attacks on the induction ------------------------------------------------------------------

  @spec down(integer()) :: integer()
  def down(0), do: 0
  def down(n), do: down(n - 1)

  # It runs forever for a number below zero, and that is not "zero".
  law true_down(n :: non_neg_integer()), do: down(n) == 0
  law false_down(n :: integer()), do: down(n) == 0

  @spec up(integer()) :: integer()
  def up(n), do: up(n + 1)

  law false_up(n :: integer()), do: up(n) == 0
  law false_up_itself(n :: integer()), do: up(n) == up(n)
  law false_up_caught(n :: integer()), do: caught(n) == 0

  @spec caught(integer()) :: integer()
  def caught(n) do
    up(n)
  catch
    _, _ -> 0
  end

  # The same arguments in another order are not smaller.
  @spec swapped(list(), list()) :: list()
  def swapped(a, b), do: swapped(b, a)

  law false_swapped(a :: list(), b :: list()), do: swapped(a, b) == []

  # One gets smaller while the other grows, and then they change places.
  @spec seesaw(non_neg_integer(), non_neg_integer()) :: non_neg_integer()
  def seesaw(0, b), do: seesaw(b + 1, 0)
  def seesaw(a, b), do: seesaw(a - 1, b + 1)

  law false_seesaw(a :: non_neg_integer(), b :: non_neg_integer()), do: seesaw(a, b) == 0

  # The smaller number is outside of what the law speaks about.
  law false_condition(n :: integer()), do: far(n) == 0
  law false_required(n :: integer()), requires: n > 5, do: far(n) == 0
  law true_required(n :: integer()), requires: n > 5, do: far(n) == 5

  @spec far(integer()) :: integer()
  def far(5), do: 5
  def far(n) when n > 5, do: far(n - 1)
  def far(_), do: 0

  # The smaller list is not of the declared type.
  @spec odd([term(), ...]) :: integer()
  def odd([_]), do: 1
  def odd([_ | rest]), do: odd(rest)

  law true_odd(a :: [term(), ...]), do: odd(a) == 1
  law false_odd(a :: list()), do: odd(a) == 1

  @spec even?(integer()) :: boolean()
  def even?(0), do: true
  def even?(n), do: not even?(n - 1)

  law true_even(n :: non_neg_integer()), do: even?(n + 1) != even?(n)
  law false_even(n :: integer()), do: even?(n + 1) != even?(n)

  # It fails for the first time at 7.
  law false_late(a :: [integer()]), do: length(a) < 7
  law false_later(n :: non_neg_integer()), do: down(n) == div(n, 100)

  # A failure that is not used.
  law false_unused(a :: [integer()]) do
    _ = Enum.map(a, &div(1, &1))
    length(a) >= 0
  end

  law true_unused(a :: [pos_integer()]) do
    _ = Enum.map(a, &div(1, &1))
    length(a) >= 0
  end
end
