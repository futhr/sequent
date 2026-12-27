defmodule Sequent.DisplayTest do
  @moduledoc "SQ12-T12. A helper, a caller and two possible orders of the same calls."

  use ExUnit.Case, async: true

  alias Sequent.Laws
  alias Sequent.Program
  alias Sequent.Test.Display

  @moduletag :soundness

  test "only overlapping reads expose the stale increment" do
    assert Display.visit(:stale, :serial) == {38_017, 38_017}
    assert Display.visit(:stale, :overlap) == {38_017, 38_018}

    for order <- [:serial, :overlap] do
      assert Display.visit(:current, order) == {38_017, 38_017}
    end
  end

  @tag :engine
  test "each failing example breaks its own claim on the VM" do
    results = check([])
    assert %{verdict: :refuted, example: %{arguments: [n, seen]}} = results.old_count
    assert seen in 0..n and n in 0..38_017
    refute Display.press(:stale, n, seen) == Display.bump(n)

    assert %{verdict: :refuted, example: %{arguments: [:overlap]}} = results.stale_visits
    assert_twins(results)
  end

  @tag :engine
  test "without random calls neither stale claim can be proved" do
    results = check(runs: 0)
    assert results.old_count.verdict in [:unknown, :refuted]
    assert results.stale_visits.verdict in [:unknown, :refuted]
    assert_twins(results)
  end

  defp assert_twins(results) do
    for name <- [:increment, :current_count, :current_visits] do
      assert %{verdict: :proved, assumptions: []} = Map.fetch!(results, name)
    end
  end

  defp check(opts) do
    program = Program.new(own: [Display])
    goals = Laws.goals(program, [Display])
    {:ok, %{answers: answers}} = Laws.run(program, goals, opts)
    Map.new(answers, fn %{claim: {:law, {Display, name, _}}} = answer -> {name, answer} end)
  end
end
