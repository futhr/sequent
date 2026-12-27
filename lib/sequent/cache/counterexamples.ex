defmodule Sequent.Cache.Counterexamples do
  @moduledoc """
  Saves failing inputs so the next run can try them first.

  Editing a literal can change which inputs the generator picks. Replaying a previous
  failure lets you test the fix against the exact call from the report. The call still
  has to satisfy the current typespec and preconditions before it can refute a claim.
  """

  alias Sequent.Answer
  alias Sequent.Store

  @doc "Returns the most recent failing arguments for each claim, without duplicates."
  @spec inputs(Store.t() | nil, [Answer.claim()]) :: [[term()]]
  def inputs(store, claims) do
    for claim <- claims,
        {:ok, arguments} <- [Store.fetch_term(store, key(claim))],
        uniq: true,
        do: arguments
  end

  @doc "Saves a failing input unless it contains a function tied to the previous build."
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
