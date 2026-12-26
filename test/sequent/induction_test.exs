defmodule Sequent.InductionTest do
  use ExUnit.Case, async: true

  alias Sequent.Laws
  alias Sequent.Program
  alias Sequent.Test.Inductions

  @moduletag :engine
  @moduletag :soundness

  # Nothing is run here, so that only the reasoning stands between a false law and `proved`.
  setup_all do
    program = Program.new(own: [Inductions])

    {:ok, %{answers: answers}} =
      Laws.run(program, Laws.goals(program, [Inductions]), jobs: 4, runs: 0)

    %{answers: for(%{claim: {_, {_, name, _}}} = answer <- answers, do: {"#{name}", answer})}
  end

  defp verdicts(answers, start) do
    for {name, answer} <- answers, String.starts_with?(name, start), do: {name, answer.verdict}
  end

  test "no false law is proved", %{answers: answers} do
    found = verdicts(answers, "false_")
    assert length(found) >= 25

    assert [] ==
             for({_, verdict} = law when verdict not in [:unknown, :proved_if] <- found, do: law)

    # `up(n) == up(n)` holds if `up/1` returns, and it never does.
    assert [{"false_up_itself", answer}] =
             for({_, %{verdict: :proved_if}} = law <- answers, do: law)

    assert answer.assumptions == [{:returns, {Inductions, :up, 1}, nil}]
  end

  test "every true law is", %{answers: answers} do
    found = verdicts(answers, "true_")
    assert length(found) >= 20
    assert [] == for({_, verdict} = law when verdict != :proved <- found, do: law)
  end
end
