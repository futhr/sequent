defmodule Sequent.ShortTest do
  use ExUnit.Case, async: true

  alias Sequent.Laws
  alias Sequent.Program
  alias Sequent.Test.Short

  @moduletag :soundness

  setup_all do
    program = Program.new(own: [Short])
    goals = Laws.goals(program, [Short])
    {:ok, %{answers: unseen}} = Laws.run(program, goals, jobs: 4, runs: 0)
    {:ok, %{answers: seen}} = Laws.run(program, goals, jobs: 4)
    by_name = &Map.new(&1, fn %{claim: {:law, {_, name, _}}} = answer -> {name, answer} end)
    %{unseen: by_name.(unseen), seen: by_name.(seen)}
  end

  test "an open claim says for how long lists it holds", %{unseen: laws} do
    assert %{verdict: :unknown, up_to: 4} = laws.holds_total
    # With two lists there are more lengths to go through.
    assert %{verdict: :unknown, up_to: 3} = laws.holds_both
    assert %{verdict: :unknown, up_to: 4} = laws.holds_not_empty
    assert %{verdict: :unknown, up_to: nil} = laws.not_about_lists
  end

  test "a claim that fails for a longer list is not proved", %{unseen: unseen, seen: seen} do
    assert %{verdict: :unknown, up_to: 4} = unseen.breaks_at_five
    assert %{verdict: :refuted, example: %{arguments: [[_, _, _, _, _]]}} = seen.breaks_at_five
  end

  test "a claim that fails for a short list is refuted, but only by running it", context do
    assert %{verdict: :unknown, up_to: nil} = context.unseen.breaks_at_once
    assert %{verdict: :refuted} = context.seen.breaks_at_once

    # No random list has these values.
    assert %{verdict: :unknown, up_to: nil} = context.unseen.breaks_for_rare_values

    assert %{verdict: :refuted, example: %{arguments: [[a, b]]}} =
             context.seen.breaks_for_rare_values

    assert a == b + 7_001
  end
end
