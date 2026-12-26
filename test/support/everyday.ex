defmodule Sequent.Test.Everyday do
  @moduledoc """
  A module as people write it, with a claim of every kind: a law, an `@ensures`, and the two that come by themselves.
  """

  use Sequent

  @type item :: %{name: atom(), price: non_neg_integer(), count: pos_integer()}

  @ensures result >= 0
  @spec total([item()]) :: integer()
  def total([]), do: 0
  def total([%{price: price, count: count} | rest]), do: price * count + total(rest)

  @spec names([item()]) :: [atom()]
  def names(items), do: Enum.map(items, & &1.name)

  # An empty cart has no most expensive item.
  @spec dearest([item()]) :: item()
  def dearest(items), do: Enum.max_by(items, & &1.price)

  @spec cheapest_and_dearest([item(), ...]) :: {item(), item()}
  def cheapest_and_dearest(items), do: Enum.min_max_by(items, & &1.price)

  law nothing_costs_nothing(), do: total([]) == 0

  law more_costs_more(item :: item(), items :: [item()]),
    do: total([item | items]) >= total(items)
end
