defmodule Sequent.Test.Claims.Money do
  @moduledoc """
  Amounts in cents: splitting a bill, discounts, fees, a ledger.

  Each `true_` law has a `false_` twin, which is the same claim with a mistake that people make.
  """

  use Sequent, check: :contracts

  # -- Splitting a bill --------------------------------------------------------------------------

  @doc "Splits an amount so that nothing is lost. The first ones pay what is left over."
  @spec split(non_neg_integer(), pos_integer()) :: [non_neg_integer()]
  def split(amount, 1), do: [amount]

  def split(amount, people) do
    share = div(amount + people - 1, people)
    [share | split(amount - share, people - 1)]
  end

  law true_split_adds_up(amount :: non_neg_integer(), people :: pos_integer()) do
    Enum.sum(split(amount, people)) == amount
  end

  law true_split_has_one_for_each(amount :: non_neg_integer(), people :: pos_integer()) do
    length(split(amount, people)) == people
  end

  @spec split_evenly(non_neg_integer(), pos_integer()) :: [non_neg_integer()]
  def split_evenly(amount, people), do: shares(div(amount, people), people)

  @spec shares(non_neg_integer(), non_neg_integer()) :: [non_neg_integer()]
  defp shares(_, 0), do: []
  defp shares(share, people), do: [share | shares(share, people - 1)]

  law false_split_adds_up(amount :: non_neg_integer(), people :: pos_integer()) do
    Enum.sum(split_evenly(amount, people)) == amount
  end

  law false_split_has_one_for_each(amount :: non_neg_integer(), people :: pos_integer()) do
    length(split(amount, people)) == amount
  end

  # -- Discounts and fees ------------------------------------------------------------------------

  @type percent :: 0..100

  @spec discounted(non_neg_integer(), percent()) :: non_neg_integer()
  def discounted(price, percent), do: price - div(price * percent, 100)

  law true_discount_is_never_negative(price :: non_neg_integer(), percent :: percent()) do
    discounted(price, percent) >= 0 and discounted(price, percent) <= price
  end

  law false_discount_is_never_negative(price :: non_neg_integer(), percent :: 0..200) do
    discounted(price, percent) >= 0
  end

  law true_full_discount_is_free(price :: non_neg_integer()), do: discounted(price, 100) == 0
  law false_small_discount_helps(price :: pos_integer()), do: discounted(price, 1) < price

  @spec fee(non_neg_integer()) :: non_neg_integer()
  def fee(amount) when amount < 1_000, do: 25
  def fee(amount) when amount < 100_000, do: 25 + div(amount - 1_000, 100)
  def fee(_), do: 1_015

  law true_fee_never_falls(a :: non_neg_integer(), b :: non_neg_integer()), requires: a <= b do
    fee(a) <= fee(b)
  end

  law false_fee_rises(a :: non_neg_integer(), b :: non_neg_integer()), requires: a < b do
    fee(a) < fee(b)
  end

  # -- A ledger ----------------------------------------------------------------------------------

  @type entry :: {:in, non_neg_integer()} | {:out, non_neg_integer()}

  @spec balance([entry()]) :: integer()
  def balance([]), do: 0
  def balance([{:in, amount} | rest]), do: amount + balance(rest)
  def balance([{:out, amount} | rest]), do: balance(rest) - amount

  law true_balance_adds_up(a :: [entry()], b :: [entry()]) do
    balance(a ++ b) == balance(a) + balance(b)
  end

  law false_balance_is_never_negative(entries :: [entry()]), do: balance(entries) >= 0

  @spec reversed([entry()]) :: [entry()]
  def reversed([]), do: []
  def reversed([{:in, amount} | rest]), do: [{:out, amount} | reversed(rest)]
  def reversed([{:out, amount} | rest]), do: [{:in, amount} | reversed(rest)]

  law true_reversal_cancels(entries :: [entry()]) do
    balance(entries ++ reversed(entries)) == 0
  end

  law false_reversal_changes_nothing(entries :: [entry()]) do
    balance(reversed(entries)) == balance(entries)
  end

  @spec transfer(%{from: integer(), to: integer()}, integer()) ::
          {:ok, %{from: integer(), to: integer()}} | {:error, :amount | :funds}
  def transfer(_, amount) when amount <= 0, do: {:error, :amount}
  def transfer(%{from: from}, amount) when from < amount, do: {:error, :funds}

  def transfer(accounts, amount),
    do: {:ok, %{accounts | from: accounts.from - amount, to: accounts.to + amount}}

  law true_transfer_keeps_the_total(
        accounts :: %{from: integer(), to: integer()},
        amount :: integer()
      ) do
    case transfer(accounts, amount) do
      {:ok, after_it} ->
        after_it.from + after_it.to == accounts.from + accounts.to and after_it.from >= 0

      {:error, _} ->
        true
    end
  end

  law false_transfer_always_works(
        accounts :: %{from: pos_integer(), to: integer()},
        amount :: pos_integer()
      ) do
    match?({:ok, _}, transfer(accounts, amount))
  end
end
