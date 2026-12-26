defmodule Sequent.LoopsTest do
  use ExUnit.Case, async: true

  alias Sequent.Program
  alias Sequent.Sweep
  alias Sequent.Test.Loops

  @moduletag :engine
  @moduletag :soundness

  # Nothing is run here, so that only the reasoning stands between a trap and `proved`.
  setup_all do
    program = Program.new(own: [Loops])
    {:ok, answers} = Sweep.run(program, Sweep.functions(program, [Loops]), jobs: 4, runs: 0)

    %{
      answers:
        for(%{claim: {:never_raises, {_, name, _}}} = answer <- answers, do: {name, answer})
    }
  end

  defp named(answers, start) do
    for {name, answer} <- answers,
        String.starts_with?("#{name}", start),
        do: {name, answer.verdict}
  end

  test "a function that may run forever is never proved to return", %{answers: answers} do
    traps = named(answers, "trap_")
    assert length(traps) == 21
    assert [] == for({_, :proved} = trap <- traps, do: trap)
  end

  test "a function with a measure is", %{answers: answers} do
    assert [] ==
             for(
               {_, verdict} = found when verdict != :proved <- named(answers, "ends_"),
               do: found
             )
  end

  test "what is out of reach is not claimed", %{answers: answers} do
    assert [later_state: :proved_if, later_two_measures: :proved_if] =
             answers |> named("later_") |> Enum.sort()
  end
end
