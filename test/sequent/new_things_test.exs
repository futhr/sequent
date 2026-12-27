defmodule Sequent.NewThingsTest do
  @moduledoc """
  Since Erlang/OTP 28 a compiled expression is a reference, so two of them are never equal, not even for one text. A proof must not
  take them for equal. What they match is the same all the same.
  """
  use ExUnit.Case, async: true

  alias Sequent.Against
  alias Sequent.Against.Changes
  alias Sequent.Check
  alias Sequent.Generate
  alias Sequent.Library
  alias Sequent.Peer
  alias Sequent.Program
  alias Sequent.Runner
  alias Sequent.Test.Reading
  alias Sequent.Test.Versions

  @moduletag :soundness

  @erlang [
            :array,
            :base64,
            :binary,
            :dict,
            :gb_sets,
            :gb_trees,
            :lists,
            :maps,
            :math,
            :orddict,
            :ordsets,
            :proplists
          ] ++
            [:queue, :re, :sets, :string, :unicode, :uri_string, :erlang]

  # For functions without a `@spec`, and for arguments that are odd.
  @pool [[], [1], ["a"], "a", "abc", 1, 2, %{a: 1}, :a, [a: 1], {1, 2}, ~c"ab", 1.5]

  test "a function that is called pure gives the same twice" do
    program = Program.new()

    erlang =
      for module <- @erlang,
          {name, arity} <- module.module_info(:exports),
          Library.purity({module, name, arity}) in [:pure, :new],
          do: {:new, module, name, arity}

    functions = Reading.functions(program) ++ erlang
    assert length(functions) > 1_000

    differ =
      functions
      |> Task.async_stream(&{&1, differs?(program, &1)}, timeout: 120_000)
      |> Enum.flat_map(fn {:ok, {{_, module, name, arity}, differs?}} ->
        if differs?, do: [{module, name, arity}], else: []
      end)

    assert differ -- Library.new_each_time() == []
    # On an older Erlang/OTP an expression is a plain value.
    if System.otp_release() >= "28",
      do: assert({Regex, :compile, 2} in differ and {:re, :compile, 2} in differ)

    assert {:binary, :compile_pattern, 1} in differ
  end

  defp differs?(program, function) do
    {_, module, name, _} = function

    run =
      &Runner.run(fn -> quietly(module, name, &1) end,
        reductions: 100_000,
        heap_words: 1_000_000,
        guard: 1_000
      )

    Enum.any?(inputs(program, function), fn input ->
      {first, second} = {run.(input), run.(input)}
      first != :limit and second != :limit and first !== second
    end)
  end

  defp inputs(program, {_, module, name, arity} = function) do
    :rand.seed(:exsss, {:erlang.phash2(function), 1, 1})
    pool = for _ <- 1..12, do: for(_ <- 1..arity//1, do: Enum.random(@pool))

    with [signature | _] <- Program.signatures(program, function),
         {:ok, inputs} <-
           Generate.arguments(program, {:new, module}, signature, count: 8, seed: {module, name}),
         do: inputs ++ pool,
         else: (_ -> pool)
  end

  defp quietly(module, name, arguments) do
    {result, _} = Code.with_diagnostics(fn -> apply(module, name, arguments) end)
    result
  end

  @texts ["", "a", "ab", "b a-b", "a1b22", "é", <<255>>]

  test "what only looks at matches does not see which expression it has" do
    for {module, name, arity} = function <- Library.only_match(),
        text <- @texts,
        source <- ["a", "(a)|b", ""] do
      [first, second] = for _ <- 1..2, do: Runner.run(fn -> looks(function, source, text) end)
      assert {function, text, source, first} == {function, text, source, second}
      # One that raises for each text would show nothing.
      if text == "ab" and source == "a",
        do: assert({module, name, arity, elem(first, 0)} == {module, name, arity, :returned})
    end
  end

  # The expression is made anew for each call.
  defp looks({Kernel, :=~, 2}, source, text), do: text =~ Regex.compile!(source)
  defp looks({Regex, name, 1}, source, _), do: apply(Regex, name, [Regex.compile!(source)])

  defp looks({Regex, name, arity}, source, text),
    do: apply(Regex, name, [Regex.compile!(source), text | rest(name, arity - 2)])

  defp looks({String, :contains?, 2}, source, text),
    do: String.contains?(text, :binary.compile_pattern(source))

  defp looks({String, name, arity}, source, text),
    do: apply(String, name, [text, Regex.compile!(source) | rest(name, arity - 2)])

  defp looks({:binary, name, arity}, source, text),
    do: apply(:binary, name, [text, :binary.compile_pattern(source) | rest(name, arity - 2)])

  defp looks({:re, name, arity}, source, text) do
    {:ok, pattern} = :re.compile(source)
    apply(:re, name, [text, pattern | rest(name, arity - 2)])
  end

  defp rest(_, 0), do: []
  defp rest(:replace, 1), do: ["-"]
  defp rest(:replace, 2), do: ["-", []]
  defp rest(_, 1), do: [[]]

  @source ~S'''
  defmodule Sequent.Test.NewThings do
    use Sequent

    def word, do: ~r/^\w+$/
    def made(text), do: Regex.compile!(text)
    def word?(text), do: text =~ ~r/^\w+$/
    def cut(text), do: String.split(text, ~r/,/)

    law false_literal(), do: ~r/a/ === ~r/a/
    law false_loose(), do: ~r/a/ == ~r/a/
    law false_named(), do: word() === word()
    law false_made(text :: String.t()), do: (a = made(text); b = made(text); a === b)
    law false_compiled(text :: String.t()), do: Regex.compile(text) === Regex.compile(text)
    law false_splitter(text :: String.t()), do: String.splitter(text, ",") === String.splitter(text, ",")
    law false_inside(x :: integer()), do: [{x, word()}] == [{x, word()}]
    law false_key(), do: map_size(%{word() => 1, word() => 2}) == 1

    law true_one(), do: (a = word(); a === a)
    law true_match(text :: String.t()), do: word?(text) === word?(text)
    law true_cut(text :: String.t()), do: cut(text) === cut(text)
    law true_apart(text :: String.t()), do: Regex.match?(word(), text) === Regex.match?(~r/^\w+$/, text)

    @spec false_branch(String.t()) :: :ok
    def false_branch(text), do: if(Regex.compile(text) === Regex.compile(text), do: :ok, else: :no)

    @spec true_source() :: :ok
    def true_source, do: if(Regex.source(word()) === Regex.source(word()), do: :ok, else: :no)

    @spec false_twice() :: :ok
    def false_twice, do: if(word() == word(), do: :ok, else: :no)

    @spec false_far([integer()]) :: :ok
    def false_far([]), do: if(word() == word(), do: :ok, else: :no)
    def false_far([_ | rest]), do: false_far(rest)
  end
  '''

  @tag :engine
  test "two expressions are not taken for equal, and what they match is" do
    program = Versions.single(@source)

    for runs <- [0, 100] do
      {:ok, answers} = Check.run(program, [Sequent.Test.NewThings], runs: runs, jobs: 4)

      for %{claim: {kind, {_, name, _}}} = answer <- answers do
        good? = answer.verdict in [:proved, :proved_if, :proved_if_returns]

        case {kind, Atom.to_string(name)} do
          {:law, "true_" <> _} -> assert {name, answer.verdict} == {name, :proved}
          {:never_raises, _} -> :ok
          {_, "true_" <> _} -> assert {name, good?} == {name, true}
          {_, "false_" <> _} -> refute {name, good?} == {name, true}
          _ -> :ok
        end
      end

      # On this Erlang/OTP all of them are false, and running them shows it.
      if runs > 0 and System.otp_release() >= "28" do
        refuted = for %{verdict: :refuted, claim: {:law, {_, name, _}}} <- answers, do: name

        assert [:false_compiled, :false_literal, :false_loose, :false_splitter] -- refuted == []
      end
    end
  end

  # Before Erlang/OTP 28 some of the bytes of such an expression are left to chance, whenever two names have a different length.
  test "code that was compiled again is not edited" do
    source = ~S'''
    defmodule Sequent.Test.Named do
      def word, do: ~r/(?<x1>a)(?<much_longer_name>b)(?<mid_name>c)(?<y>d)/
      def word?(text), do: text =~ ~r/(?<x1>a)(?<much_longer_name>b)(?<mid_name>c)(?<y>d)/
    end
    '''

    for _ <- 1..10 do
      for _ <- 1..50,
          do: Regex.compile!(Enum.random(["zzzzz(?<qq>a)", "(?<p>a)(?<ooooooooooo>b)"]))

      assert Changes.list(Versions.program(source, source)).edited == []
    end
  end

  test "of two results, what is around an expression is compared" do
    differ? = fn a, b -> Peer.differ?({{:returned, a}, {:returned, b}}) end
    [a, b, longer] = Enum.map(["a", "a", "aa"], &Regex.compile!/1)

    refute differ?.(a, b)
    refute differ?.([{1, a}], [{1, b}])
    refute differ?.(%{a => 1, b => 2}, %{a => 2, b => 1})
    assert differ?.(a, longer)
    assert differ?.([{1, a}], [{2, b}])
    assert differ?.(%{key: a}, %{key: nil})
    assert differ?.(%{key: a}, %{other: b})
  end

  @tag :engine
  test "two versions that make the same expressions are the same" do
    old = ~S'''
    defmodule Sequent.Test.NewVersions do
      def pair(x), do: {~r/a/, x, 1 + 1}
      def made(x), do: {Regex.compile!("a"), [x], 1 + 1}
      def other(x), do: {~r/a/, x}
      def equal, do: ~r/a/ == ~r/a/
      def first(x), do: String.replace(x, ~r/a/, "")
      def one_less(x), do: (_ = ~r/b/; {~r/a/, x})
    end
    '''

    new =
      old
      |> String.replace("1 + 1", "2")
      |> String.replace("def other(x), do: {~r/a/, x}", "def other(x), do: {~r/aa/, x}")
      |> String.replace("~r/a/ == ~r/a/", "true")
      |> String.replace(~S|(_ = ~r/b/; {~r/a/, x})|, "{~r/a/, x}")
      |> String.replace(~S|String.replace(x, ~r/a/, "")|, ~S|Regex.replace(~r/a/, "#{x}", "")|)

    program = Versions.program(old, new)
    {:ok, answers} = Against.run(program, Changes.list(program).edited, jobs: 2)

    verdicts =
      for %{claim: {:same, {_, name, _}}} = answer <- answers,
          into: %{},
          do: {name, answer.verdict}

    assert %{pair: :proved, made: :proved, one_less: :proved} = verdicts
    assert verdicts.other == :unknown
    assert verdicts.equal == :unknown
  end
end
