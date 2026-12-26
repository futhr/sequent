defmodule Sequent.Earlier do
  @moduledoc """
  Remembers the arguments with which a claim failed, and tries them first in the next run.

  Random arguments depend on the code, because the numbers in it are used. So after an edit, a failure could be missed that was there
  before. With this, whoever repairs a function sees whether the repair works for the very call that was shown.

  The arguments are only tried. Whether they still fit the `@spec`, pass `@requires` and fail is seen by running the code.
  """

  alias Sequent.Answer
  alias Sequent.Store

  @doc "The arguments with which these claims failed in the last run in which they did."
  @spec inputs(Store.t() | nil, [Answer.claim()]) :: [[term()]]
  def inputs(store, claims) do
    for claim <- claims,
        {:ok, arguments} <- [Store.fetch_term(store, key(claim))],
        uniq: true,
        do: arguments
  end

  @doc "Keeps the arguments of an example. A function among them is not kept, because it belongs to the code that made it."
  @spec keep(Store.t() | nil, Answer.claim(), Answer.example()) :: :ok
  def keep(store, claim, %{arguments: arguments}) do
    if function?(arguments), do: :ok, else: Store.put_term(store, key(claim), arguments)
  end

  defp key(claim), do: Store.key(inspect({:failed_with, claim}))

  defp function?(value) when is_function(value), do: true
  defp function?([head | tail]), do: function?(head) or function?(tail)
  defp function?(value) when is_tuple(value), do: value |> Tuple.to_list() |> function?()
  defp function?(value) when is_map(value), do: value |> Map.to_list() |> function?()
  defp function?(_), do: false
end
