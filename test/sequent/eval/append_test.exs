defmodule Sequent.Eval.AppendTest do
  use ExUnit.Case, async: true

  alias Sequent.Laws
  alias Sequent.Test.Generated
  alias Sequent.Test.Versions

  @moduletag :soundness

  @source """
  defmodule AppendClaims do
    use Sequent, check: :contracts

    law improper(x :: term()) do
      if is_tuple(x), do: [nil | x] === List.insert_at([], 0, nil) ++ x, else: true
    end

    law via_lists(x :: term()) do
      if is_tuple(x), do: [nil | x] === :lists.append(List.insert_at([], 0, nil), x), else: true
    end

    law proper(xs :: [integer()]) do
      [nil | xs] === List.insert_at([], 0, nil) ++ xs
    end

    def copy([]), do: []
    def copy([x | xs]), do: if(x == 0, do: {}, else: [x | copy(xs)])

    law all_paths(xs :: [integer()]) do
      is_list(copy(xs))
    end

    law empty(x :: term()) do
      [] ++ x === x
    end
  end
  """

  @tag :engine
  test "SQ03-R49 keeps proofs independent of compiler assumptions about list tails" do
    program = Versions.single(@source, own: [AppendClaims])
    goals = Laws.goals(program, [AppendClaims])
    {:ok, %{answers: answers}} = Laws.run(program, goals, runs: 0)

    verdicts =
      Map.new(answers, fn %{claim: {:law, {AppendClaims, name, _}}} = answer ->
        {name, answer.verdict}
      end)

    assert verdicts == %{
             improper: :unknown,
             via_lists: :unknown,
             all_paths: :unknown,
             proper: :proved,
             empty: :proved
           }
  end

  @tag :engine
  test "the optimiser regression stays open even without input generation" do
    results = Generated.run([1_798_379_535_112], 30)
    law = Enum.find(results, &(&1.law == :law_9))
    assert law.answer == :open
  end

  test "a VM counterexample counts even when turning off optimisation changes the answer" do
    assert Generated.misread?(%{compiler: true, misread: [{{}, 0}]})
    assert Generated.wrong?(%{compiler: true, breaks: {{}, 0}, answer: :proved, misread: []})
  end
end
