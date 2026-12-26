defmodule Sequent.LemmasTest do
  use ExUnit.Case, async: true

  alias Sequent.Contract
  alias Sequent.Facts
  alias Sequent.Goal
  alias Sequent.Laws
  alias Sequent.Message
  alias Sequent.Program
  alias Sequent.Report
  alias Sequent.Test.Lemmas

  @moduletag :engine
  @moduletag :soundness

  setup_all do
    program = Program.new(own: [Lemmas])
    goals = Laws.goals(program, [Lemmas])
    {:ok, %{answers: reasoned}} = Laws.run(program, goals, jobs: 4, runs: 0)

    %{program: program, reasoned: by_name(reasoned)}
  end

  defp by_name(answers), do: Map.new(answers, fn %{claim: {_, {_, name, _}}} = a -> {name, a} end)

  defp goal(program, name) do
    [contract] =
      for %{kind: :law, name: ^name} = contract <- Contract.all(program, Lemmas), do: contract

    [goal] = Goal.all(program, contract)
    goal
  end

  test "a law can use another one, wherever it stands in the file", %{reasoned: answers} do
    assert %{verdict: :proved, assumptions: []} = answers.true_insert_keeps_order
    assert %{verdict: :proved, assumptions: []} = answers.true_sort_sorts
    assert %{verdict: :unknown} = answers.open_sort_sorts
  end

  test "a law that nobody asked about is looked at when it is used", %{program: program} do
    {:ok, %{answers: [answer]}} =
      Laws.run(program, [[goal(program, :true_sort_sorts)]], jobs: 1)

    assert answer.verdict == :proved
  end

  test "the condition of a used law has to hold", %{reasoned: answers} do
    assert %{verdict: :unknown} = answers.false_without_condition
  end

  test "a used law without a proof is named", %{reasoned: answers} do
    assert %{verdict: :unknown} = answers.false_late
    assert %{verdict: :proved_if, assumptions: [assumption]} = answers.false_uses_late
    assert assumption == {:law, {Lemmas, :false_late, 1}}
    assert Message.assumption(assumption) == "the law false_late holds"
    refute answers.false_sort_empties.verdict == :proved
  end

  test "a used law that failed proves nothing", %{program: program} do
    claims = [[goal(program, :false_sort_empties)], [goal(program, :false_insert_drops)]]
    {:ok, %{answers: [uses, wrong]}} = Laws.run(program, claims, jobs: 1)
    assert wrong.verdict == :refuted
    assert uses.verdict in [:refuted, :unknown]
  end

  test "a law is recognised by calls that mention all of its variables", %{program: program} do
    assert {:ok, %{sides: [outer, inner]}} =
             Facts.law(program, goal(program, :true_insert_keeps_order), nil)

    assert {{:new, Lemmas, :sorted?, 1}, [^inner]} = outer
    assert {{:new, Lemmas, :insert, 2}, [{:var, 0, 0}, {:var, 0, 1}]} = inner
    assert :error = Facts.law(program, goal(program, :true_not_usable), nil)
  end

  test "a named law that cannot be used is pointed out", %{program: program, reasoned: answers} do
    assert %{verdict: :unknown, detail: {:not_used, [:true_not_usable]}} =
             answer = answers.open_with_useless_law

    assert program |> Report.claim(answer) |> IO.iodata_to_binary() =~
             "The law true_not_usable was of no use here"
  end

  describe "a mistake is an error when the module compiles:" do
    test "a law that uses itself" do
      assert_raise CompileError, ~r/the law a uses itself, directly or through other laws/, fn ->
        compile("""
        law a(x :: integer()), uses: [:b], do: x == x
        law b(x :: integer()), uses: [:a], do: x == x
        """)
      end
    end

    test "a law that is not there" do
      assert_raise CompileError, ~r/the law a uses c, and there is no law with that name/, fn ->
        compile("law a(x :: integer()), uses: [:c], do: x == x")
      end
    end

    test "something that is not a name" do
      assert_raise CompileError, ~r/`uses:` is a list with the names of other laws/, fn ->
        compile("law a(x :: integer()), uses: :b, do: x == x")
      end
    end
  end

  defp compile(body) do
    number = System.unique_integer([:positive])
    Code.compile_string("defmodule Sequent.Test.Lemma#{number} do\nuse Sequent\n#{body}\nend")
  end
end
