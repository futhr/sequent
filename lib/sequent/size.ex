defmodule Sequent.Size do
  @moduledoc """
  Whether a value is small, counted as if nothing in it were shared.

  Two parts of a value can be the same place in memory. After `t = {t, t}`, done forty times, a value fits in a few lines of memory,
  but whoever copies it, compares it or counts it in one native operation goes through a million million parts, and cannot be
  stopped. This looks at no more parts than it was told, and the VM can stop it at any time.
  """

  @doc """
  Is the value not larger than so many words?

      iex> Sequent.Size.within?([1, 2, 3], 10)
      true
      iex> huge = Enum.reduce(1..100, [], fn _, t -> {t, t} end)
      iex> Sequent.Size.within?(huge, 1_000)
      false
  """
  @spec within?(term(), non_neg_integer()) :: boolean()
  def within?(term, words), do: left(term, words) >= 0

  # What is left of the words after this value. Below zero nothing is counted any more.
  defp left(_, words) when words < 0, do: words
  defp left([head | tail], words), do: left(tail, left(head, words - 2))

  defp left(term, words) when is_tuple(term),
    do: elements(term, tuple_size(term), words - tuple_size(term) - 1)

  defp left(term, words) when is_map(term),
    do: term |> :maps.iterator() |> :maps.next() |> pairs(words - 2 * map_size(term) - 3)

  # What a function took along is copied with it.
  defp left(term, words) when is_function(term) do
    {:env, env} = :erlang.fun_info(term, :env)
    left(env, words - 5)
  end

  # Large binaries are not copied, but they are compared.
  defp left(term, words) when is_bitstring(term), do: words - 3 - div(bit_size(term), 512)

  defp left(term, words) when is_integer(term) or is_float(term),
    do: words - :erts_debug.flat_size(term)

  defp left(_, words), do: words

  defp elements(_, 0, words), do: words
  defp elements(_, _, words) when words < 0, do: words
  defp elements(tuple, at, words), do: elements(tuple, at - 1, left(elem(tuple, at - 1), words))

  defp pairs(:none, words), do: words
  defp pairs(_, words) when words < 0, do: words

  defp pairs({key, value, rest}, words),
    do: rest |> :maps.next() |> pairs(left(value, left(key, words)))
end
