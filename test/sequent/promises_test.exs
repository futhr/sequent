defmodule Sequent.PromisesTest do
  use ExUnit.Case, async: true

  alias Sequent.Laws
  alias Sequent.Program
  alias Sequent.Test.Promises
  alias Sequent.Test.Versions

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

  test "a contract without a proof is named by whatever leans on it, and one that fell is not used" do
    source = fn body ->
      """
      defmodule Contracts.Leaning do
        use Sequent

        @ensures result > n
        @spec up(integer()) :: integer()
        def up(n), do: #{body}

        law more(n :: integer()), do: up(n) > n
      end
      """
    end

    law = fn body ->
      program = Versions.single(source.(body))

      {:ok, %{answers: answers}} =
        Laws.run(program, Laws.goals(program, [Contracts.Leaning]), jobs: 2, runs: 0)

      for %{claim: {kind, _}} = answer <- answers,
          into: %{},
          do: {kind, {answer.verdict, answer.assumptions}}
    end

    assert %{ensures: {:proved, []}, law: {:proved, []}} = law.("n + 1")
    hidden = law.("n + 1 + 0 * :persistent_term.get(:up, 0)")
    refute hidden.ensures == {:proved, []}
    refute hidden.law == {:proved, []}
    assert %{ensures: {:unknown, _}, law: {:unknown, _}} = law.("n - 1")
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
