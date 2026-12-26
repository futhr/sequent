defmodule Sequent.Engine.SessionTest do
  use ExUnit.Case, async: true

  alias Sequent.Engine.Command
  alias Sequent.Engine.Session
  alias Sequent.Test.FakeEngine

  doctest Sequent.Engine.Reply
  doctest Sequent.Engine.Session

  @closed "(set-logic ALL)\n(assert false)\n(check-sat)\n"
  # A cube is never the sum of two cubes. No solver finds that out by itself.
  @hard """
  (set-logic ALL)
  (declare-const x Int)(declare-const y Int)(declare-const z Int)
  (assert (and (> x 2) (> y 2) (> z 2) (= (+ (* x x x) (* y y y)) (* z z z))))
  (check-sat)
  """

  defp session(opts \\ []) do
    {:ok, session} = Session.new(opts)
    session
  end

  describe "with the real engine" do
    test "answers questions in order and forgets between them" do
      named =
        "(set-logic ALL)\n(declare-const x Int)\n(assert (= x 1))\n(assert (= x 2))\n(check-sat)\n"

      again = "(set-logic ALL)\n(declare-const x Int)\n(assert (= x 1))\n(check-sat)\n"
      {first, session} = Session.ask(session(), named)
      {second, session} = Session.ask(session, again)
      {third, session} = Session.ask(session, @closed)
      assert [first, second, third] == [:closed, :open, :closed]
      Session.stop(session)
    end

    test "gives up after a counted number of steps, at the same point each time" do
      session = session(steps: 20_000)
      {first, session} = Session.ask(session, @hard)
      port = session.port
      {second, session} = Session.ask(session, @hard)
      assert {first, second} == {:budget, :budget}
      assert session.port == port, "a counted limit keeps the process"
      Session.stop(session)
    end

    test "a time-out is a failure, and the process is not used again" do
      session = session(steps: 1_000_000_000, guard: 200)
      {answer, session} = Session.ask(session, @hard)
      assert answer == {:failed, :timeout}
      assert session.port == nil
      assert {:closed, session} = Session.ask(session, @closed)
      Session.stop(session)
    end

    test "a question with an error is a failure, and the next one works" do
      {answer, session} =
        Session.ask(session(), "(set-logic ALL)\n(assert nonsense)\n(check-sat)\n")

      assert {:failed, _} = answer
      assert session.port == nil
      assert {:closed, session} = Session.ask(session, @closed)
      Session.stop(session)
    end

    test "an expired deadline is refused before anything is sent" do
      past = System.monotonic_time(:millisecond) - 1
      assert {{:failed, :expired}, session} = Session.ask(session(), @closed, deadline: past)
      assert session.port == nil and session.asked == 0
    end

    test "survives a formula that would overflow the stack of the VM" do
      depth = 200_000
      nested = [String.duplicate("(not ", depth), "true", String.duplicate(")", depth)]

      {answer, session} =
        Session.ask(session(), ["(set-logic ALL)\n(assert ", nested, ")\n(check-sat)\n"])

      assert answer == :open or match?({:failed, _}, answer)
      Session.stop(session)
    end
  end

  describe "with an engine that misbehaves" do
    test "a crash is a failure" do
      session = session(path: FakeEngine.script("read -r line; echo oops; exit 3"))
      assert {{:failed, {:exit, 3, "oops"}}, %{port: nil}} = Session.ask(session, @closed)
    end

    test "an engine that is gone while a long question is written is a failure too" do
      long = [@closed, String.duplicate(";" <> String.duplicate("x", 98) <> "\n", 40_000)]

      for script <- ["exit 0", "read -r line; exit 0", "read -r line; kill -9 $$"] do
        path = FakeEngine.script(script)

        for _ <- 1..10 do
          assert {{:failed, {:exit, _, _}}, %{port: nil}} = Session.ask(session(path: path), long)
        end
      end

      refute_received _
    end

    test "a hang is a failure, and the process is gone afterwards" do
      path = FakeEngine.hanging("read -r line")
      session = session(path: path, guard: 1)
      assert {{:failed, :timeout}, %{port: nil}} = Session.ask(session, @closed)
      refute FakeEngine.running?(path)
    end

    test "a reply that is no answer is a failure" do
      for reply <- ["unsat unsat", "(error \"x\")", "", "UNSAT", "sat\nunsat"] do
        session = session(path: FakeEngine.answering(String.replace(reply, "\"", "\\\"")))
        assert {{:failed, {:reply, _}}, %{port: nil}} = Session.ask(session, @closed)
      end
    end

    test "a second reply after the tag is a failure" do
      path =
        FakeEngine.script("""
        while read -r line; do
          case "$line" in *echo*) printf 'unsat\\n"sequent-1"\\nunsat\\n"sequent-2"\\n' ;; esac
        done
        """)

      assert {{:failed, {:reply, _}}, %{port: nil}} = Session.ask(session(path: path), @closed)
    end

    test "a reply that belongs to another question is a failure" do
      path =
        FakeEngine.script("""
        while read -r line; do
          case "$line" in *echo*) printf 'unsat\\n"sequent-0"\\n' ;; esac
        done
        """)

      assert {{:failed, :timeout}, _} = Session.ask(session(path: path, guard: 1), @closed)
    end
  end

  test "the engine ends when the process that owns it dies" do
    parent = self()

    owner =
      spawn(fn ->
        {_, session} = Session.ask(session(), @closed)
        send(parent, {:os_pid, Port.info(session.port, :os_pid)})
        Process.sleep(:infinity)
      end)

    assert_receive {:os_pid, {:os_pid, pid}}, 5_000
    Process.exit(owner, :kill)
    assert gone?(pid, 50)
  end

  test "a time limit kills a program that does not end" do
    path = FakeEngine.hanging()
    assert Command.run(path, [], 50) == {:error, :timeout}
    refute FakeEngine.running?(path)
  end

  defp gone?(_, 0), do: false

  defp gone?(pid, tries) do
    case System.cmd("/bin/sh", ["-c", "kill -0 $1", "sh", "#{pid}"], stderr_to_stdout: true) do
      {_, 0} -> Process.sleep(50) && gone?(pid, tries - 1)
      _ -> true
    end
  end

  describe "values" do
    @question "(set-logic ALL)\n(declare-const a Int)\n(assert (> a 100))\n(check-sat)\n"

    defp more(texts), do: fn known -> Enum.reject(texts, &is_map_key(known, &1)) end

    @tag :engine
    test "come with an open question, and the session goes on" do
      session = session([])
      assert {{:ok, %{"a" => a}}, session} = Session.values(session, @question, more(["a"]))
      assert a > 100
      assert {:none, session} = Session.values(session, @closed, more(["a"]))
      # What does not exist has no value.
      assert {:none, %{port: nil} = session} = Session.values(session, @question, more(["b"]))
      assert {:closed, session} = Session.ask(session, @closed)
      Session.stop(session)
    end

    @tag :engine
    test "are asked for no more than five times" do
      session = session([])
      endless = fn known -> ["(+ a #{map_size(known)})"] end
      assert {{:ok, values}, session} = Session.values(session, @question, endless)
      assert map_size(values) == 5
      Session.stop(session)
    end

    test "are not taken from an engine that hangs, dies or says something else" do
      for script <- ["exit 3", "echo oops", "read -r line; echo sat"] do
        session = session(path: FakeEngine.script(script), guard: 100)
        assert {:none, %{port: nil}} = Session.values(session, @question, more(["a"]))
      end

      path = FakeEngine.hanging("read -r line")

      assert {:none, %{port: nil}} =
               Session.values(session(path: path, guard: 1), @question, more(["a"]))

      refute FakeEngine.running?(path)
    end
  end
end
