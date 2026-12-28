defmodule Sequent.ProofAdvisor do
  @moduledoc """
  Ranks existing proposals without supplying evidence.

  The host calls `rank/1` outside a check and saves the candidate IDs,
  provider revision and response. Use `order/2` on the saved reply in
  a tactic's `plan/1`. Keep the candidate list in reviewed code. Only
  the IDs cross the provider boundary.

      iex> steps = [{"first", :a}, {"second", :b}]
      iex> Sequent.ProofAdvisor.order(steps, {:ok, ["second", "first"]})
      [:b, :a]
      iex> Sequent.ProofAdvisor.order(steps, {:ok, ["invented"]})
      [:a, :b]
  """

  @doc "Ranks a finite list of candidate IDs in a host-initiated request."
  @callback rank([String.t()]) :: {:ok, [String.t()]} | :refused | {:error, term()}

  @doc "Reorders proposals only when the reply is an exact permutation of unique IDs."
  @spec order([{String.t(), a}], term()) :: [a] when a: term()
  def order(candidates, {:ok, ids}) when is_list(ids) and length(ids) == length(candidates) do
    by_id = Map.new(candidates)

    if map_size(by_id) == length(ids) and Enum.all?(ids, &is_binary/1) and
         Enum.sort(ids) == Enum.sort(Map.keys(by_id)),
       do: Enum.map(ids, &Map.fetch!(by_id, &1)),
       else: original(candidates)
  end

  def order(candidates, _), do: original(candidates)

  defp original(candidates), do: Enum.map(candidates, &elem(&1, 1))
end
