defmodule Sequent.Eval.ReduceTest do
  use ExUnit.Case, async: true

  alias Sequent.Laws
  alias Sequent.Test.Versions

  @moduletag :soundness
  @moduletag :engine

  @source """
  defmodule Marks do
    use Sequent, check: :contracts

    def join(:full, _), do: :full
    def join(_, :full), do: :full
    def join(_, _), do: :empty

    law retained(xs :: list()) do
      Enum.reduce([:full | xs], &join/2) == :full
    end

    law lost(xs :: list()) do
      Enum.reduce([:full | xs], fn item, _ -> item end) == :full
    end

    law order(x :: integer(), y :: integer()) do
      Enum.reduce([x, y], &-/2) == y - x
    end
  end
  """

  test "SQ03-R18 uses the first element once, in the accumulator position" do
    answers = check(runs: 0)
    assert %{verdict: :proved, assumptions: []} = answers.retained
    assert %{verdict: :proved, assumptions: []} = answers.order
    refute answers.lost.verdict == :proved
  end

  test "a reducer that discards the accumulator has a reproducible counterexample" do
    assert %{verdict: :refuted, example: %{arguments: [xs]}} = check([]).lost
    refute Enum.reduce([:full | xs], fn item, _ -> item end) == :full
  end

  defp check(opts) do
    program = Versions.single(@source, own: [Marks])
    {:ok, %{answers: answers}} = Laws.run(program, Laws.goals(program, [Marks]), opts)
    Map.new(answers, fn %{claim: {:law, {Marks, name, _}}} = answer -> {name, answer} end)
  end
end
