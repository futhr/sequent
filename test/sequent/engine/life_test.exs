defmodule Sequent.Engine.LifeTest do
  @moduledoc "What an engine is given when it starts, and that none is left when nobody needs it any more."
  use ExUnit.Case, async: true

  alias Sequent.Engine
  alias Sequent.Engine.Pinned
  alias Sequent.Engine.Session
  alias Sequent.Test.FakeEngine

  # x is between 0 and `bound`, and the engine is asked whether it can be `n`.
  defp question(n, bound),
    do:
      "(set-logic ALL)\n(declare-const x Int)\n(assert (<= 0 x #{bound}))\n(assert (= x #{n}))\n(check-sat)\n"

  defp session(path, opts \\ []) do
    {:ok, session} = Session.new([path: path] ++ opts)
    session
  end

  test "a program sees nothing of the environment, and gets no word from the code" do
    # What it says is no answer, so all of it comes back with the failure.
    path =
      FakeEngine.script("""
      while read -r line; do
        case "$line" in *echo*)
          tag=${line#*\\"}; /usr/bin/env; echo "folder $PWD"; for word in "$@"; do echo "word $word"; done
          echo "\\"${tag%\\"*}\\"" ;;
        esac
      done
      """)

    System.put_env("SEQUENT_TEST_SECRET", "do not tell")
    on_exit(fn -> System.delete_env("SEQUENT_TEST_SECRET") end)

    {{:failed, {:reply, said}}, _} =
      Session.ask(session(path), "; a secret of the code\n(check-sat)\n")

    lines = String.split(said, "\n")

    # A shell sets a few variables by itself.
    names =
      for line <- lines,
          [name, _] <- [String.split(line, "=", parts: 2)],
          not String.contains?(line, " "),
          do: name

    assert names -- ["PWD", "SHLVL", "_", "OLDPWD"] == []
    refute said =~ "do not tell"

    words = for "word " <> word <- lines, do: word
    assert words != []
    assert Enum.all?(words, &String.starts_with?(&1, "--"))
    refute Enum.any?(words, &(&1 =~ "secret"))

    # It does not stand in the project, where a file could have a name that it looks for.
    assert [folder] = for("folder " <> folder <- lines, do: folder)
    refute String.starts_with?(folder, File.cwd!())
  end

  test "an answer that comes too late is never taken for the next question's" do
    # The first question gets its answer after two seconds, and the engine that gave it is gone by then.
    path =
      FakeEngine.script("""
      while read -r line; do
        case "$line" in *echo*)
          tag=${line#*\\"}; sleep 2; echo unsat; echo "\\"${tag%\\"*}\\"" ;;
        esac
      done
      """)

    session = session(path, guard: 200)
    assert {{:failed, :timeout}, %{port: nil} = session} = Session.ask(session, "(check-sat)")
    Process.sleep(2_200)
    refute_received _
    # Nor does it reach a session with a real engine.
    {:ok, real} = Pinned.locate(:cvc5)
    assert {:open, session} = Session.ask(%{session | path: real, guard: 10_000}, question(1, 3))
    Session.stop(session)
  end

  @tag :engine
  test "an engine that is new for each question says the same as one that has answered many" do
    items = for n <- 0..30, do: {n, rem(n * 11, 31)}
    ask = fn {n, bound}, session -> Session.ask(session, question(n, bound)) end

    renew = fn item, session ->
      {answer, session} = ask.(item, session)
      {answer, Session.stop(session)}
    end

    {:ok, used} = Engine.map(items, [jobs: 2], ask)
    assert {:ok, ^used} = Engine.map(items, [jobs: 2], renew)
    assert Enum.uniq(used) |> Enum.sort() == [:closed, :open]
  end

  # Again and again an engine is gone, in the middle of a question or between two.
  @tag :engine
  test "each answer belongs to its question while engines are killed" do
    items = for n <- 1..3_000, do: {n, rem(n * 7_919, 3_000)}
    killed = :counters.new(1, [])

    ask = fn {n, bound}, session ->
      if rem(n, 60) == 0, do: kill_soon(session.port, rem(n, 7), killed)
      {answer, session} = Session.ask(session, question(n, bound))
      {{n, bound, answer}, session}
    end

    {:ok, answers} = Engine.map(items, [jobs: 8], ask)
    assert length(answers) == 3_000

    for {n, bound, answer} when answer in [:open, :closed] <- answers,
        do: assert({n, answer} == {n, if(n <= bound, do: :open, else: :closed)})

    failed = Enum.count(answers, fn {_, _, answer} -> match?({:failed, _}, answer) end)
    # A kill between two questions does not always cost an answer, and never more than one.
    assert failed in 1..:counters.get(killed, 1)
  end

  # While its port is open, the number still belongs to the engine.
  defp kill_soon(nil, _, _), do: :ok

  defp kill_soon(port, milliseconds, killed) do
    spawn(fn ->
      Process.sleep(milliseconds)

      with {:os_pid, pid} <- Port.info(port, :os_pid) do
        :counters.add(killed, 1, 1)
        System.cmd("/bin/sh", ["-c", "kill -9 $1", "sh", "#{pid}"], stderr_to_stdout: true)
      end
    end)
  end

  # A cube is never the sum of two cubes, and no solver finds that out by itself.
  @hard "(set-logic ALL)(declare-const x Int)(declare-const y Int)(declare-const z Int)" <>
          "(assert (and (> x 2) (> y 2) (> z 2) (= (+ (* x x x) (* y y y)) (* z z z))))(check-sat)"

  # Another VM starts an engine, says which process it is, and goes on with `then`.
  defp other_vm(work) do
    code = """
    {:ok, session} = Sequent.Engine.Session.new(steps: 1_000_000_000, guard: 2_000)
    {:closed, session} = Sequent.Engine.Session.ask(session, "(set-logic ALL)(assert false)(check-sat)")
    {:os_pid, engine} = Port.info(session.port, :os_pid)
    IO.puts("engine \#{engine} vm \#{System.pid()}")
    #{work}
    """

    elixir = System.find_executable("elixir")
    arguments = ["-pa", Path.join(:code.lib_dir(:sequent), "ebin"), "-e", code]

    port =
      Port.open({:spawn_executable, elixir}, [
        :binary,
        :exit_status,
        :stderr_to_stdout,
        line: 1_000,
        args: arguments
      ])

    {port, started(port)}
  end

  defp started(port) do
    receive do
      {^port, {:data, {:eol, "engine " <> rest}}} ->
        [engine, "vm", vm] = String.split(rest)
        {engine, vm}

      {^port, {:data, _}} ->
        started(port)

      {^port, {:exit_status, status}} ->
        flunk("the other VM ended with #{status}")
    after
      30_000 -> flunk("the other VM did not start")
    end
  end

  defp gone?(pid, tries) do
    case System.cmd("/bin/sh", ["-c", "kill -0 $1", "sh", pid], stderr_to_stdout: true) do
      {_, 0} when tries == 0 -> false
      {_, 0} -> Process.sleep(100) && gone?(pid, tries - 1)
      _ -> true
    end
  end

  @endings [
    {"stops", "System.halt(0)", false},
    {"stops in the middle of a question",
     "spawn(fn -> Process.sleep(200); System.halt(0) end); Sequent.Engine.Session.ask(session, hard)",
     false},
    {"is killed", "Process.sleep(:infinity)", true},
    {"is killed in the middle of a question", "Sequent.Engine.Session.ask(session, hard)", true}
  ]

  @tag :engine
  test "no engine is left when its VM is gone, however that happened" do
    left =
      @endings
      |> Task.async_stream(
        fn {name, work, kill?} ->
          {port, {engine, vm}} = other_vm("hard = #{inspect(@hard)}\n" <> work)

          if kill? do
            Process.sleep(200)
            System.cmd("/bin/sh", ["-c", "kill -9 $1", "sh", vm])
          end

          assert_receive {^port, {:exit_status, _}}, 10_000
          # A busy one notices at its time limit, which is two seconds here.
          {name, gone?(engine, 60)}
        end,
        timeout: 60_000,
        max_concurrency: 4
      )
      |> Enum.map(fn {:ok, answer} -> answer end)

    assert left == for({name, _, _} <- @endings, do: {name, true})
  end
end
