defmodule Sequent.EngineTest do
  use ExUnit.Case, async: true

  alias Sequent.Engine
  alias Sequent.Engine.Session
  alias Sequent.Test.FakeEngine

  # x is between 0 and n, and the engine is asked whether it can be n.
  defp question(n, bound) do
    """
    (set-logic ALL)
    (declare-const x Int)
    (assert (and (<= 0 x) (< x #{bound})))
    (assert (= x #{n}))
    (check-sat)
    """
  end

  test "the number of workers and the order of questions change no answer" do
    items = for n <- 1..40, do: {n, rem(n * 7, 40)}
    expected = for {n, bound} <- items, do: if(n >= bound, do: :closed, else: :open)
    ask = fn {n, bound}, session -> Session.ask(session, question(n, bound)) end

    for jobs <- [1, 2, 8] do
      assert Engine.map(items, [jobs: jobs], ask) == {:ok, expected}
    end

    assert Engine.map(Enum.reverse(items), [jobs: 4], ask) == {:ok, Enum.reverse(expected)}
  end

  # Two squares that add up to a number.
  defp squares(sum) do
    """
    (set-logic ALL)
    (declare-const x Int)
    (declare-const y Int)
    (assert (and (< 0 x) (<= x y) (< y 20)))
    (assert (= (+ (* x x) (* y y)) #{sum}))
    (check-sat)
    """
  end

  # The step limit of the session is far too small for these. The second attempt has two million.
  test "a question that is too long gets a second attempt, and its answer counts" do
    {:ok, session} = Session.new(steps: 100)
    {closed, open} = {squares(67), squares(65)}

    assert {:budget, session} = Session.ask(session, closed)
    assert {:budget, session} = Session.ask(session, open)
    assert {:proved, session} = Engine.prove(session, closed)
    assert {:open, session} = Engine.prove(session, open)
    assert {:budget, session} = Engine.prove(session, open, retry: false)
    Session.stop(session)
  end

  test "nothing to do needs no engine" do
    assert Engine.map([], [], fn _, session -> {:never, session} end) == {:ok, []}
  end

  test "workers recover from an engine that crashes now and then" do
    path =
      FakeEngine.script("""
      n=0
      while read -r line; do
        case "$line" in *echo*)
          n=$((n + 1))
          [ $n -gt 3 ] && exit 9
          tag=${line#*\\"}; echo unsat; echo "\\"${tag%\\"*}\\""
        esac
      done
      """)

    ask = fn _, session -> Session.ask(session, "(check-sat)") end
    assert {:ok, answers} = Engine.map(Enum.to_list(1..20), [jobs: 2, path: path], ask)
    assert Enum.count(answers, &(&1 == :closed)) >= 14
    assert Enum.all?(answers, &(&1 == :closed or match?({:failed, {:exit, 9, _}}, &1)))
    refute FakeEngine.running?(path)
  end

  test "a missing program is reported before any work" do
    assert Engine.ready() == :ok
    message = Engine.Pinned.explain({:missing, :cvc5})
    assert message =~ "mix sequent.setup"
  end
end
