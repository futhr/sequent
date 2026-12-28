defmodule Sequent.ProvidersTest do
  use ExUnit.Case, async: true

  alias Sequent.DecisionModel
  alias Sequent.Estimator
  alias Sequent.ProofAdvisor
  alias Sequent.Tactic

  @moduletag :soundness

  doctest ProofAdvisor

  test "SQ10-R14 accepts finite distributions and rejects unchecked model text" do
    reply = %{label: "yes", score: 1000, probabilities: %{"yes" => 1000, "no" => 0}}
    assert {:ok, ^reply} = DecisionModel.validate(reply, ~w(yes no))
    assert {:ok, %{label: "no"}} = DecisionModel.validate(%{label: "no"}, ~w(yes no))

    for other <- [
          %{reply | score: -1},
          %{reply | score: 0.9},
          %{reply | label: "unknown"},
          %{reply | probabilities: %{"yes" => 999, "no" => 0}},
          %{reply | probabilities: %{"yes" => 1000}},
          Map.put(reply, :proved, true),
          %{label: "yes", score: nil},
          nil
        ] do
      assert {:error, _} = DecisionModel.validate(other, ~w(yes no))
    end
  end

  test "SQ10-R15 rankings can only permute a complete set of supplied steps" do
    a = Tactic.induct([1])
    b = Tactic.prefixes([[:tick]])
    steps = [{"split", a}, {"cycle", b}]
    rank = {:ok, ~w(cycle split)}
    assert [^b, ^a] = ProofAdvisor.order(steps, rank)

    for malformed <- [
          nil,
          :refused,
          {:error, :timeout},
          {:ok, ["cycle"]},
          {:ok, ["cycle", "cycle"]},
          {:ok, ["cycle", "other"]},
          {:ok, [b, :proved]},
          {:ok, ["cycle" | :invalid]}
        ] do
      assert [^a, ^b] = ProofAdvisor.order(steps, malformed)
    end
  end

  test "SQ11-R15 a confident wrong decision and a missing reply are separate observations" do
    series = %{model: "v1", policy: "cutoff-950", dataset: "sample-1"}

    rows =
      for {id, label, decision} <- [
            {"a", :deny, :allow},
            {"b", :deny, :deny},
            {"c", :allow, :deny},
            {"d", :allow, :abstain},
            {"e", :allow, :lost},
            {"f", :allow, :allow}
          ],
          do: {id, series, label, decision}

    assert {:ok, result} = Estimator.summarize(rows)

    assert result == %{
             series: series,
             requests: 6,
             positives: 4,
             negatives: 2,
             false_approvals: 1,
             false_refusals: 1,
             abstentions: 1,
             lost: 1,
             failures: 4
           }

    for invalid <- [
          [],
          [hd(rows) | rows],
          [{"", series, :deny, :deny}],
          [{"g", %{series | policy: "changed"}, :deny, :deny} | rows],
          [{"g", series, :deny, :proved} | rows]
        ] do
      assert {:error, _} = Estimator.summarize(invalid)
    end
  end
end
