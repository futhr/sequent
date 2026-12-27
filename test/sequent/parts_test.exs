defmodule Sequent.PartsTest do
  @moduledoc "Parts of a function that are not understood, parts that are known, and functions that are too large to read."
  use ExUnit.Case, async: true

  alias Sequent.Eval.Call
  alias Sequent.Laws
  alias Sequent.Program
  alias Sequent.State
  alias Sequent.Sweep
  alias Sequent.Test.Versions
  alias Sequent.Value

  @moduletag :engine

  defp swept(source, opts) do
    program = Versions.single(source)

    {:ok, answers} =
      Sweep.run(program, Sweep.functions(program, Program.modules(program, :new)), opts)

    for %{claim: {kind, {_, name, _}}} = answer <- answers, into: %{}, do: {{kind, name}, answer}
  end

  defp laws(source, opts) do
    program = Versions.single(source)

    {:ok, %{answers: answers}} =
      Laws.run(program, Laws.goals(program, Program.modules(program, :new)), opts)

    for %{claim: {:law, {_, name, _}}} = answer <- answers, into: %{}, do: {name, answer}
  end

  test "a function of a module whose code is not in its file is an unknown part" do
    source = fn name, option, body ->
      "defmodule Parts.#{name} do\n#{option}\n@spec next(integer()) :: integer()\ndef next(n), do: #{body}\nend\n"
    end

    caller = source.("Caller", "", "Parts.Closed.next(n) + 1")
    open = source.("Closed", "", "n + 1")

    verdict = fn closed ->
      program = Program.new(new: Versions.compile(closed <> caller))
      {:ok, answers} = Sweep.run(program, Sweep.functions(program, [Parts.Caller]), runs: 0)

      for %{claim: {kind, _}} = answer <- answers,
          into: %{},
          do: {kind, {answer.verdict, answer.assumptions, Enum.map(answer.unknowns, & &1.what)}}
    end

    assert %{never_raises: {:proved, [], []}, keeps_spec: {:proved, [], []}} = verdict.(open)
    closed = verdict.(source.("Closed", "@compile {:debug_info, false}", "n + 1"))
    assert {:unknown, _, [{:call, {Parts.Closed, :next, 1}}]} = closed.never_raises
    refute match?({:proved, [], _}, closed.keeps_spec)
  end

  # Each of these is something that Sequent does not follow, on a line of its own.
  @unknown [
    asks: ":ets.lookup(n, :key)",
    waits: "receive do x -> x after 0 -> n end",
    applies: "apply(Function.identity(String), :upcase, [n])",
    outside: ":inet.getifaddrs()",
    decodes: "(fn <<a::utf8, _::binary>> -> a end).(n)",
    absent: "Parts.Nowhere.call(n)"
  ]

  @tag :soundness
  test "each unknown part is named with its line, and nothing good is assumed about it" do
    functions =
      for {name, code} <- @unknown do
        """
        @spec #{name}(term()) :: :fine
        def #{name}(n) do
          _ = {:before, n}
          _ = #{code}
          :fine
        end

        """
      end

    laws =
      for {name, code} <- @unknown do
        """
        law #{name}_returns(n :: term()) do
          _ = #{code}
          true
        end

        law #{name}_is_steady(n :: term()), do: (#{code}) === (#{code})
        law #{name}_is_no_atom(n :: term()), do: not is_atom((#{code}))
        """
      end

    source = "defmodule Parts.Unknown do\n#{functions}\nend"
    lines = source |> String.split("\n") |> Enum.with_index(1)

    for {{kind, name}, answer} <- swept(source, runs: 0, jobs: 2), kind == :never_raises do
      # Sometimes the answer is a condition: "proved, if this call returns".
      assert {name, true} == {name, answer.verdict in [:unknown, :proved_if]}
      code = @unknown[name]
      [expected] = for {text, line} <- lines, text == "  _ = #{code}", do: line

      named =
        for(part <- answer.unknowns ++ answer.sites, do: part.at.line) ++
          for({:returns, _, at} <- answer.assumptions, do: at.line)

      assert {name, [expected]} == {name, Enum.uniq(named)}
    end

    # No law may use that the part is harmless. "It gives the same twice" holds for code that asks nothing.
    for {name, answer} <-
          laws("defmodule Parts.Laws do\nuse Sequent\n#{laws}\nend", runs: 0, jobs: 2) do
      assert {name, false} == {name, answer.verdict in [:proved, :proved_if]}
    end
  end

  @tag :soundness
  test "a loop over known elements is followed to its end, until the steps are used up" do
    source = """
    defmodule Parts.Loops do
      use Sequent, check: :contracts

      @spec down(integer()) :: integer()
      def down(0), do: 0
      def down(n), do: 1 + down(n - 1)

      @spec size(list()) :: integer()
      def size([]), do: 0
      def size([_ | rest]), do: 1 + size(rest)

      law short(), do: down(100) == 100
      law short_and_wrong(), do: down(30) == 29
      law short_list(), do: size(#{inspect(Enum.to_list(1..60), limit: :infinity)}) == 60
      law long(), do: down(1_000) == 1_000
      law long_and_wrong(), do: down(1_000) == 999
    end
    """

    state = State.new(Versions.single(source), equations: true)
    {n, state} = State.literal(state, 1_000)
    {_, state} = Call.named(state, {:new, Parts.Loops, :down, 1}, [n])
    assert state.equations.unfolded == []

    answers = laws(source, runs: 0, jobs: 2)
    assert %{verdict: :proved} = answers.short
    assert %{verdict: :proved} = answers.short_list
    assert %{verdict: :unknown, kind: :budget} = answers.long

    for name <- [:short_and_wrong, :long_and_wrong],
        do: assert(%{verdict: :unknown} = answers[name])
  end

  test "a function that is too large to read leaves nothing behind" do
    lines = for n <- 1..1_500, do: "x = if(x == #{n}, do: {x, #{n}}, else: x)"

    program =
      Versions.single("""
      defmodule Parts.Large do
        @spec large(term()) :: term()
        def large(x) do
          #{Enum.join(lines, "\n    ")}
          x
        end

        @spec calls(term()) :: term()
        def calls(x), do: large(x)
      end
      """)

    read = fn name ->
      state = State.new(program, call_fuel: 200)
      {value, state} = State.fresh(state, :V)
      Call.read(state, {:new, Parts.Large, name, 1}, [Value.new(value)])
    end

    {result, state} = read.(:calls)
    assert result.known == nil

    # One line for the argument and a few for a result of which nothing is known. The function has 1,500 cases.
    assert length(state.items) < 10
    assert [%{what: {:call, {Parts.Large, :large, 1}}}] = state.unknowns

    # When it is the function that was asked about, the limit is the reason.
    {:ok, answers} = Sweep.run(program, [{:new, Parts.Large, :large, 1}], runs: 0)

    assert [_ | _] =
             for(
               %{claim: {_, {_, :large, _}}, verdict: :unknown, kind: :budget} = a <- answers,
               do: a
             )
  end

  # The names in the source are the same. For the compiler they are different variables, and so they have to be here.
  @tag :soundness
  test "two variables with one name are told apart" do
    source = """
    defmodule Parts.Hygiene do
      defmacro shadow(value) do
        quote do
          x = 1
          {x, unquote(value)}
        end
      end
    end

    defmodule Parts.Shadowed do
      use Sequent
      require Parts.Hygiene

      law kept(y :: integer()) do
        x = y
        {1, z} = Parts.Hygiene.shadow(x)
        x == y and z == y
      end

      law mixed_up(y :: integer()) do
        x = y
        {_, _} = Parts.Hygiene.shadow(x)
        x == 1
      end
    end
    """

    # The macro has to be there when the second module is compiled.
    Code.put_compiler_option(:debug_info, true)
    beams = for {_, beam} <- Code.compile_string(source, "lib/hygiene.ex"), do: beam
    program = Program.new(new: beams)

    {:ok, %{answers: answers}} =
      Laws.run(program, Laws.goals(program, [Parts.Shadowed]), runs: 0, jobs: 1)

    assert [:proved, :unknown] = for(answer <- answers, do: answer.verdict)
  end

  @tag :soundness
  test "walking a value of unknown origin is an assumption, and is named" do
    answers =
      swept(
        """
        defmodule Parts.Walks do
          @spec any(Enumerable.t()) :: list()
          def any(values), do: Enum.map(values, fn x -> {x} end)

          @spec list([term()]) :: list()
          def list(values), do: Enum.map(values, fn x -> {x} end)
        end
        """,
        runs: 0,
        jobs: 2
      )

    assert %{verdict: :proved, assumptions: []} = answers[{:keeps_spec, :list}]
    assert %{assumptions: assumptions} = answers[{:keeps_spec, :any}]
    assert Enum.any?(assumptions, &match?({:walk, _, _}, &1))
  end

  @tag :soundness
  test "a `@spec` with several clauses is kept only if each of them is" do
    answers =
      swept(
        """
        defmodule Parts.Clauses do
          @spec kept(integer()) :: integer()
          @spec kept(atom()) :: atom()
          def kept(x) when is_integer(x), do: x + 1
          def kept(x), do: x

          @spec swapped(integer()) :: atom()
          @spec swapped(atom()) :: integer()
          def swapped(x) when is_integer(x), do: x + 1
          def swapped(x), do: x

          @spec one_wrong(integer()) :: integer()
          @spec one_wrong(atom()) :: atom()
          def one_wrong(nil), do: 0
          def one_wrong(x), do: x
        end
        """,
        runs: 0,
        jobs: 2
      )

    assert %{verdict: :proved} = answers[{:keeps_spec, :kept}]

    for name <- [:swapped, :one_wrong],
        do: refute(answers[{:keeps_spec, name}].verdict in [:proved, :proved_if])
  end

  test "a number in a guard is among the inputs that are tried" do
    program =
      Versions.single("""
      defmodule Parts.Guarded do
        @spec rare(integer()) :: integer()
        def rare(n) when n == 48_213_777, do: raise("rare")
        def rare(n), do: n
      end
      """)

    {:ok, twice} =
      Sequent.Engine.map([1, 2], [jobs: 1], fn _, session ->
        signature = hd(Program.signatures(program, {:new, Parts.Guarded, :rare, 1}))

        {Sequent.Generate.arguments(program, {:new, Parts.Guarded}, signature,
           count: 400,
           seed: 7,
           literals: Sequent.Generate.literals(program, {:new, Parts.Guarded, :rare, 1})
         ), session}
      end)

    assert [same, same] = twice
    assert {:ok, inputs} = same
    assert [48_213_777] in inputs
  end
end
