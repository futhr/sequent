defmodule Sequent.DecisionModel do
  @moduledoc """
  A host adapter for a classifier, local model or external prediction service.

  The application calls `predict/2` and maps a provider's response to a
  finite vocabulary. Keep labels as binaries. Optional scores and probability
  masses use thousandths. Record the rounding rule with the model revision.

  `validate/2` checks shape and range. A valid reply can still be wrong.
  Check the policy for every allowed output, including an abstention or
  missing reply. Measure accuracy separately with `Sequent.Estimator`.
  """

  @type prediction :: %{
          optional(:score) => 0..1000,
          optional(:probabilities) => %{String.t() => 0..1000},
          label: String.t()
        }

  @doc "Predicts one label. Only the host initiates inference."
  @callback predict(term(), [String.t()]) ::
              {:ok, prediction()} | :abstain | {:error, term()}

  @doc "Checks a normalized prediction against the exact set of labels supplied by the host."
  @spec validate(term(), [String.t()]) :: {:ok, prediction()} | {:error, :invalid_prediction}
  def validate(%{label: label} = reply, labels)
      when is_list(labels) and length(labels) in 1..1000 and map_size(reply) <= 3 do
    if label in labels and Enum.all?(labels, &is_binary/1) and
         Enum.uniq(labels) == labels and Enum.all?(Map.to_list(reply), &field?(&1, labels)),
       do: {:ok, reply},
       else: {:error, :invalid_prediction}
  end

  def validate(_, _), do: {:error, :invalid_prediction}

  defp field?({:label, _}, _), do: true
  defp field?({:score, n}, _), do: n in 0..1000

  defp field?({:probabilities, masses}, labels)
       when is_map(masses) and map_size(masses) == length(labels) do
    values = Map.values(masses)

    Enum.sort(Map.keys(masses)) == Enum.sort(labels) and
      Enum.all?(values, &(&1 in 0..1000)) and Enum.sum(values) == 1000
  end

  defp field?(_, _), do: false
end
