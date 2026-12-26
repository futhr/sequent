defmodule Sequent.Test.Members do
  @moduledoc """
  What can be said about ranges and sets of which not everything is known.

  What starts with `false_` has an input for which it is wrong.
  """

  use Sequent

  @spec page(integer(), pos_integer()) :: integer()
  def page(number, last), do: if(number in 1..last, do: number, else: 1)

  @spec inside?(Range.t(), integer()) :: boolean()
  def inside?(range, number), do: number in range

  @spec days(Range.t()) :: non_neg_integer()
  def days(range), do: Enum.count(range)

  @ensures result in 0..most
  @spec cap(integer(), non_neg_integer()) :: integer()
  def cap(number, most), do: number |> max(0) |> min(most)

  law true_page(number :: integer(), last :: pos_integer()), do: page(number, last) in 1..last

  law true_ends(low :: integer(), size :: non_neg_integer()),
    do: low in low..(low + size) and (low + size) in low..(low + size)

  law true_down(number :: pos_integer()), do: 1 in number..1//-1
  law true_steps(number :: non_neg_integer()), do: (2 * number) in 0..(2 * number)//2
  law true_atom(range :: Range.t()), do: :a not in range

  law true_count(low :: integer(), size :: non_neg_integer()),
    do: Enum.count(low..(low + size - 1)//1) == size

  law false_page(number :: integer(), last :: pos_integer()),
    do: page(number, last) in 1..(last - 1)//1

  law false_steps(number :: non_neg_integer()), do: (2 * number + 1) in 0..(2 * number + 1)//2
  law false_empty(low :: integer(), high :: integer()), do: low in low..high//1

  law false_count(low :: integer(), high :: integer()),
    do: Enum.count(low..high//1) == high - low + 1

  law true_put(set :: MapSet.t(integer()), x :: integer()),
    do: MapSet.member?(MapSet.put(set, x), x)

  law true_others(set :: MapSet.t(integer()), x :: integer(), y :: integer()),
    do: x == y or MapSet.member?(MapSet.put(set, x), y) == MapSet.member?(set, y)

  law true_delete(set :: MapSet.t(integer()), x :: integer()), do: x not in MapSet.delete(set, x)
  law true_in(set :: MapSet.t(), x :: term()), do: x in set == MapSet.member?(set, x)
  law true_size(set :: MapSet.t()), do: Enum.count(set) == MapSet.size(set)
  law true_new(x :: integer()), do: MapSet.member?(MapSet.new([1, 2]), x) == (x == 1 or x == 2)
  law true_same(x :: term()), do: MapSet.equal?(MapSet.new([x, x]), MapSet.new([x]))

  law false_put(set :: MapSet.t(integer()), x :: integer(), y :: integer()),
    do: MapSet.member?(MapSet.put(set, x), y)

  law false_size(set :: MapSet.t(integer()), x :: integer()),
    do: MapSet.size(MapSet.put(set, x)) == MapSet.size(set) + 1

  # `===` tells `1` from `1.0`, and so does a set.
  law false_number(x :: number()), do: MapSet.member?(MapSet.new([1]), x) == (x == 1)
end
