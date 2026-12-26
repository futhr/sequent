defmodule Sequent.HandedTest do
  use ExUnit.Case, async: true

  alias Sequent.Program
  alias Sequent.Sweep
  alias Sequent.Test.Handed

  @moduletag :engine
  @moduletag :soundness

  setup_all do
    program = Program.new(own: [Handed])
    {:ok, swept} = Sweep.run(program, Sweep.functions(program, [Handed]), jobs: 4, runs: 0)

    answers =
      for %{claim: {:never_raises, {_, name, _}}} = answer <- swept, do: {"#{name}", answer}

    %{answers: Map.new(answers)}
  end

  defp starting(answers, start),
    do: Enum.filter(answers, fn {name, _} -> String.starts_with?(name, start) end)

  test "a function that is handed on and can break a condition is reported, at the line of the call",
       %{answers: answers} do
    traps = starting(answers, "false_")
    assert length(traps) == 18

    for {name, answer} <- traps do
      assert {name, :unknown, :callee_requires} == {name, answer.verdict, answer.kind}

      assert [%{at: %{module: Handed, line: line}} | _] =
               for(
                 %{reason: {:callee_requires, {Handed, :half, 1}}} = site <- answer.sites,
                 do: site
               )

      assert (line >= answer.line and line <= answer.line + 6) or name == "false_by_another"
    end
  end

  test "one that keeps it is not", %{answers: answers} do
    twins = starting(answers, "true_")
    assert length(twins) == 11

    for {name, answer} <- twins do
      assert {name, true} == {name, answer.verdict in [:proved, :proved_if]}

      assert {name, []} ==
               {name, for(%{reason: {:callee_requires, _}} = site <- answer.sites, do: site)}
    end

    for name <- ~w[true_map true_guarded true_nested true_outside true_result],
        do: assert({name, :proved} == {name, answers[name].verdict})
  end
end
