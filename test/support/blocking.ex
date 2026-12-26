defmodule Sequent.Test.Blocking do
  @moduledoc "Functions that are quick to write and that no VM can stop, because their work happens in one native operation."

  @spec tree(non_neg_integer()) :: tuple() | []
  def tree(0), do: []

  def tree(depth) do
    # Both halves are the same place in memory.
    half = tree(depth - 1)
    {half, half}
  end

  @doc "Compares two trees with 2^depth leaves each, although both take little memory."
  @spec same?(non_neg_integer()) :: boolean()
  def same?(depth), do: tree(depth) == tree(depth)

  @spec double(integer()) :: integer()
  def double(number), do: 2 * number
end
