defmodule Sequent.PromisesTest do
  use ExUnit.Case, async: true

  alias Sequent.Laws
  alias Sequent.Program
  alias Sequent.Test.Promises

  @moduletag :engine
  @moduletag :soundness

  setup_all do
    program = Program.new(own: [Promises])
    claims = Laws.goals(program, [Promises])
    {:ok, %{answers: tried}} = Laws.run(program, claims, jobs: 4)
    {:ok, %{answers: proofs}} = Laws.run(program, claims, jobs: 4, runs: 0)
    %{tried: by_name(tried), proofs: by_name(proofs)}
  end

  defp by_name(answers) do
    Enum.group_by(answers, fn %{claim: {:ensures, {_, name, _}}} -> name end, fn answer ->
      {answer.about.text, answer.verdict, answer.assumptions}
    end)
  end

  test "each line of a contract gets an answer of its own", %{tried: tried, proofs: proofs} do
    assert [{"result > n", :refuted, []}, {"result >= n", :proved, []}] = tried.false_first
    assert [{"result >= n", :proved, []}, {"result > n", :refuted, []}] = tried.false_last
    assert [{"result > n", :unknown, _}, {"result >= n", :proved, []}] = proofs.false_first
    assert [{"result >= n", :proved, []}, {"result > n", :unknown, _}] = proofs.false_last
  end

  test "a line that does not hold is no help to others", %{proofs: proofs} do
    assert [{"result > n", :unknown, _}] = proofs.false_leans
  end

  test "what holds is proved without any assumption", %{tried: tried, proofs: proofs} do
    for answers <- [tried, proofs], name <- [:true_both, :true_pick, :true_split, :shares] do
      assert {name, []} ==
               {name,
                for(
                  {text, verdict, more} <- answers[name],
                  {verdict, more} != {:proved, []},
                  do: {text, verdict, more}
                )}
    end
  end
end
