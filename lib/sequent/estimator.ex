defmodule Sequent.Estimator do
  @moduledoc """
  Summarizes an observed sample of labelled decisions.

  An adapter turns each request, including all retries, into one row
  `{id, series, expected, actual}`. Use an independent source for the
  expected decision. The series identifies the model, policy (including
  thresholds and retries) and dataset. Change it when any of those change.

  Divide false approvals by negatives and false refusals by positives.
  A rate with no examples of its class is undefined. Abstentions and lost
  requests count as failures in the combined total. The counts describe
  the supplied sample. They give no guarantee about future requests and
  are never used as proof assumptions.
  """

  @type series :: %{model: String.t(), policy: String.t(), dataset: String.t()}
  @type decision :: :allow | :deny
  @type row :: {String.t(), series(), decision(), decision() | :abstain | :lost}
  @type summary :: %{
          series: series(),
          requests: pos_integer(),
          positives: non_neg_integer(),
          negatives: non_neg_integer(),
          false_approvals: non_neg_integer(),
          false_refusals: non_neg_integer(),
          abstentions: non_neg_integer(),
          lost: non_neg_integer(),
          failures: non_neg_integer()
        }

  @doc "Converts one host record to an observation including its independent label."
  @callback observation(term()) :: row()

  @doc "Counts one final decision per request. Rejects duplicates and mixed or incomplete series."
  @spec summarize([row()]) :: {:ok, summary()} | {:error, atom()}
  def summarize([{_, series, _, _} | _] = rows) when is_list(rows) do
    with true <- valid_series?(series),
         {:ok, counts} <- collect(rows, series) do
      {:ok, Map.put(counts, :series, series)}
    else
      false -> {:error, :invalid_series}
      error -> error
    end
  end

  def summarize(_), do: {:error, :invalid_sample}

  defp valid_series?(%{model: model, policy: policy, dataset: data} = series) do
    map_size(series) == 3 and Enum.all?([model, policy, data], &(is_binary(&1) and &1 != ""))
  end

  defp valid_series?(_), do: false

  defp collect(rows, series) do
    empty = %{
      requests: 0,
      positives: 0,
      negatives: 0,
      false_approvals: 0,
      false_refusals: 0,
      abstentions: 0,
      lost: 0,
      failures: 0
    }

    Enum.reduce_while(rows, {MapSet.new(), empty}, fn
      {id, ^series, label, actual}, {seen, counts}
      when is_binary(id) and id != "" and label in [:allow, :deny] and
             actual in [:allow, :deny, :lost, :abstain] ->
        if MapSet.member?(seen, id),
          do: {:halt, {:error, :duplicate_request}},
          else: {:cont, {MapSet.put(seen, id), count(counts, label, actual)}}

      _, _ ->
        {:halt, {:error, :invalid_observation}}
    end)
    |> case do
      {:error, _} = error -> error
      {_, counts} -> {:ok, counts}
    end
  end

  defp count(counts, label, actual) do
    population = if label == :allow, do: :positives, else: :negatives
    counts = counts |> increment(:requests) |> increment(population)

    if actual == label,
      do: counts,
      else: counts |> increment(:failures) |> increment(error_kind(actual))
  end

  defp increment(counts, key), do: Map.update!(counts, key, &(&1 + 1))
  defp error_kind(:lost), do: :lost
  defp error_kind(:abstain), do: :abstentions
  defp error_kind(:allow), do: :false_approvals
  defp error_kind(:deny), do: :false_refusals
end
