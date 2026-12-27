defmodule Sequent.WrittenTest do
  @moduledoc "Contracts and laws in surroundings that are not as tidy as in an example."
  use ExUnit.Case, async: true

  alias Sequent.Contract
  alias Sequent.Laws
  alias Sequent.Program
  alias Sequent.Sweep

  @moduletag :engine

  # The modules stay loaded, so that they can be run like those of a project.
  defp load!(source) do
    Code.put_compiler_option(:debug_info, true)

    # What this compilation says, and not what others say meanwhile.
    {modules, messages} =
      Code.with_diagnostics(fn -> Code.compile_string(source, "lib/written.ex") end)

    messages = Enum.map_join(messages, "\n", & &1.message)
    {names, binaries} = Enum.unzip(modules)
    {Program.new(new: binaries, own: names), names, messages}
  end

  defp written(program, modules, opts \\ []) do
    {:ok, %{answers: answers}} =
      Laws.run(program, Laws.goals(program, modules), [jobs: 2] ++ opts)

    for %{claim: {kind, {_, name, _}}} = answer <- answers, into: %{}, do: {{kind, name}, answer}
  end

  test "a pure function next to a process is answered" do
    {program, [module], _} =
      load!("""
      defmodule Written.Counter do
        use GenServer

        @spec next(integer()) :: integer()
        def next(count), do: count + 1

        @spec start_link(integer()) :: GenServer.on_start()
        def start_link(count), do: GenServer.start_link(__MODULE__, count, name: __MODULE__)

        @impl true
        def init(count), do: {:ok, count}

        @impl true
        def handle_call(:next, from, count) do
          send(self(), {:asked, from})
          {:reply, next(count), next(count)}
        end

        @impl true
        def handle_info({:asked, _}, count), do: {:noreply, count}
      end
      """)

    functions = Sweep.functions(program, [module])
    {:ok, answers} = Sweep.run(program, functions, jobs: 2)

    answers =
      for %{claim: {kind, {_, name, _}}} = answer <- answers,
          into: %{},
          do: {{kind, name}, answer}

    assert %{verdict: :proved} = answers[{:never_raises, :next}]
    assert %{verdict: :proved} = answers[{:keeps_spec, :next}]
    # What starts a process or sends a message is never run.
    assert %{runs: nil} = answers[{:never_raises, :start_link}]
    refute Process.whereis(module)
  end

  test "another library can have taken `@` for itself" do
    {program, _, messages} =
      load!("""
      defmodule Written.Decorator do
        defmacro __using__(_) do
          quote do
            import Kernel, except: [@: 1]
            import Written.Decorator
          end
        end

        # Everything that is not known here is an error, as with a library that wants to know each name.
        defmacro @attribute do
          name = elem(attribute, 0)
          if name not in [:spec, :doc, :moduledoc], do: raise("I do not know @" <> Atom.to_string(name))
          quote do: Kernel.@(unquote(attribute))
        end
      end

      defmodule Written.Decorated do
        use Written.Decorator
        use Sequent, at: false, check: :contracts

        requires n >= 0
        ensures result > n
        @spec more(integer()) :: integer()
        def more(n), do: n + 1

        requires n >= 0
        ensures result > n
        @spec no_more(integer()) :: integer()
        def no_more(n), do: n
      end
      """)

    assert messages == ""
    answers = written(program, [Written.Decorated])
    assert %{verdict: :proved} = answers[{:ensures, :more}]
    assert %{verdict: :refuted} = answers[{:ensures, :no_more}]
  end

  test "a law may call private functions of its own module, and of no other" do
    {program, _, messages} =
      load!("""
      defmodule Written.Inside do
        use Sequent, check: :contracts

        @spec twice(integer()) :: integer()
        def twice(n), do: double(n)

        defp double(n), do: n * 2

        law from_inside(n :: integer()), do: double(n) == n + n
      end

      defmodule Written.Outside do
        use Sequent, check: :contracts

        law from_outside(n :: integer()), do: Written.Inside.double(n) == n + n
        law public(n :: integer()), do: Written.Inside.twice(n) == n + n
      end
      """)

    # The compiler says so too.
    assert messages =~ "Written.Inside.double/1 is undefined or private"

    for opts <- [[], [runs: 0]] do
      answers = written(program, [Written.Inside, Written.Outside], opts)
      assert %{verdict: :proved} = answers[{:law, :from_inside}]
      assert %{verdict: :proved} = answers[{:law, :public}]
      refute answers[{:law, :from_outside}].verdict in [:proved, :proved_if, :proved_if_returns]
    end
  end

  test "a contract that raises, does not return or gives something else does not hold" do
    {program, [module], _} =
      load!("""
      defmodule Written.Odd do
        use Sequent, check: :contracts

        defghost forever(n), do: forever(n + 1)

        @ensures 4
        @spec gives_four(integer()) :: integer()
        def gives_four(n), do: n

        @ensures div(1, n - n) == 0
        @spec raises(integer()) :: integer()
        def raises(n), do: n

        @ensures forever(n)
        @spec loops(integer()) :: integer()
        def loops(n), do: n

        @requires 4
        @spec needs_four(integer()) :: integer()
        def needs_four(n), do: n

        @requires div(1, n - n) == 0
        @spec needs_a_failure(integer()) :: integer()
        def needs_a_failure(n), do: n

        @requires forever(n)
        @spec needs_forever(integer()) :: integer()
        def needs_forever(n), do: n

        @ensures result == n
        @spec calls_four(integer()) :: integer()
        def calls_four(n), do: needs_four(n)

        @ensures result == n
        @spec calls_a_failure(integer()) :: integer()
        def calls_a_failure(n), do: needs_a_failure(n)

        @ensures result == n
        @spec calls_forever(integer()) :: integer()
        def calls_forever(n), do: needs_forever(n)
      end
      """)

    answers = written(program, [module])

    assert %{verdict: :refuted, example: %{judged: {:returned, 4}}} =
             answers[{:ensures, :gives_four}]

    assert %{verdict: :refuted, example: %{judged: {:raised, "ArithmeticError" <> _}}} =
             answers[{:ensures, :raises}]

    # A run that is stopped is no counterexample, and no evidence either.
    assert %{verdict: :unknown} = answers[{:ensures, :loops}]

    for name <- [:calls_four, :calls_a_failure, :calls_forever],
        do: refute({name, answers[{:ensures, name}].verdict} == {name, :proved})
  end

  test "a contract that asks the world is not checked, and says what it asked" do
    {program, [module], _} =
      load!("""
      defmodule Written.Clock do
        use Sequent, check: :contracts

        @ensures result <= System.monotonic_time()
        @spec now(integer()) :: integer()
        def now(n), do: n

        @requires :rand.uniform() < 2
        @ensures result == n
        @spec lucky(integer()) :: integer()
        def lucky(n), do: n
      end
      """)

    answers = written(program, [module])

    assert %{verdict: :unknown, kind: :unsupported, runs: nil, detail: detail} =
             answers[{:ensures, :now}]

    # The compiler writes down the function behind `System.monotonic_time/0`.
    assert detail == {:erlang, :monotonic_time, 0}
    assert %{verdict: :unknown, runs: nil} = answers[{:ensures, :lucky}]
  end

  test "`implies` is known in contracts and nowhere else" do
    {_, output} =
      ExUnit.CaptureIO.with_io(:stderr, fn ->
        assert_raise CompileError, fn ->
          Code.compile_string(
            "defmodule Written.Implied do\nuse Sequent\ndef f(a), do: implies(a, a)\nend",
            "lib/implied.ex"
          )
        end
      end)

    assert output =~ "undefined function implies/2"
    assert output =~ "lib/implied.ex:3:"
  end

  test "lines that are added in front change no contract but its line" do
    source = fn space ->
      """
      defmodule Written.Moved do
        use Sequent
        #{space}
        @requires n > 0
        @ensures result > 0
        @spec f(integer()) :: integer()
        def f(n), do: n

        law at_least(n :: pos_integer()), do: f(n) >= 1
      end
      """
    end

    [before, now] =
      for space <- ["", String.duplicate("\n", 10)] do
        {program, [module], messages} = load!(source.(space))
        refute messages =~ "unused"
        for c <- Contract.all(program, module), do: {{c.kind, c.name, c.arity, c.index}, c.line}
      end

    assert Enum.map(now, &elem(&1, 0)) == Enum.map(before, &elem(&1, 0))
    assert Enum.map(now, &elem(&1, 1)) == Enum.map(before, &(elem(&1, 1) + 10))
  end
end
