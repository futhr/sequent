defmodule Sequent.Test.Swept do
  @moduledoc """
  Functions for the sweep. The name says what the sweep must answer for "never raises" and "keeps its `@spec`".

  `sure` is `proved`, `if` is `proved_if`, `half` is `proved_if_returns`, and `bad` is `refuted`.
  """

  @type money :: %{amount: non_neg_integer(), currency: :eur | :usd}

  @spec sure_sure_add(integer(), integer()) :: integer()
  def sure_sure_add(a, b), do: a + b

  @spec sure_sure_limit(integer()) :: 0..100
  def sure_sure_limit(n), do: n |> max(0) |> min(100)

  @spec sure_sure_names([atom()]) :: [String.t()]
  def sure_sure_names(list), do: Enum.map(list, &Atom.to_string/1)

  @spec sure_sure_total(money(), money()) :: {:ok, money()} | {:error, :currency}
  def sure_sure_total(%{currency: same} = a, %{currency: same} = b),
    do: {:ok, %{a | amount: a.amount + b.amount}}

  def sure_sure_total(_, _), do: {:error, :currency}

  @spec sure_bad_level(0..9) :: 0..9
  def sure_bad_level(n), do: n + 1

  @spec bad_half_parse(String.t()) :: {:ok, integer()} | :error
  def bad_half_parse(text) do
    case Integer.parse(text) do
      {n, ""} -> {:ok, n}
      :error -> :error
    end
  end

  @spec bad_half_tail([integer()]) :: [integer()]
  def bad_half_tail(list), do: tl(list)

  @spec bad_half_rare(integer()) :: :ok
  def bad_half_rare(4711), do: raise("rare")
  def bad_half_rare(_), do: :ok

  # This leans on the `@spec` of a private function, which holds, and on its end, which has a measure.
  @spec sure_sure_twice(integer()) :: integer()
  def sure_sure_twice(n), do: 2 * count(n, 0)

  @spec count(integer(), integer()) :: integer()
  defp count(n, sum) when n > 0, do: count(n - 1, sum + 1)
  defp count(_, sum), do: sum

  # Nobody knows whether this one ends for every number.
  @spec if_if_steps(pos_integer()) :: non_neg_integer()
  def if_if_steps(n), do: steps(n, 0)

  @spec steps(pos_integer(), non_neg_integer()) :: non_neg_integer()
  defp steps(1, count), do: count
  defp steps(n, count) when rem(n, 2) == 0, do: steps(div(n, 2), count + 1)
  defp steps(n, count), do: steps(3 * n + 1, count + 1)

  # This one leans on a `@spec` that is wrong.
  @spec bad_half_wrong(integer()) :: integer()
  def bad_half_wrong(n), do: 1 + wrong(n)

  @spec wrong(integer()) :: integer()
  defp wrong(n) when n > 0, do: wrong(n - 1)
  defp wrong(_), do: :none

  @spec sure_sure_price([{atom(), non_neg_integer()}], atom()) :: non_neg_integer()
  def sure_sure_price(prices, name) do
    case List.keyfind(prices, name, 0) do
      {_, price} -> price
      nil -> 0
    end
  end

  # Lists and maps inside other values keep their types.
  @spec sure_sure_inner(%{lines: [money()], note: String.t()}) ::
          {:ok, [non_neg_integer()], String.t()}
  def sure_sure_inner(order) do
    order = %{order | note: order.note <> "!"}
    {:ok, Enum.map(order.lines, & &1.amount), order.note}
  end

  # Raising is the point of these two, so only the second claim is asked.
  @spec skip_half_fetch!(%{optional(atom()) => integer()}, atom()) :: integer()
  def skip_half_fetch!(map, key), do: Map.fetch!(map, key)

  @spec skip_half_stop(atom()) :: no_return()
  def skip_half_stop(reason), do: raise(ArgumentError, "stopped: #{reason}")

  def without_a_spec(x), do: x
end
