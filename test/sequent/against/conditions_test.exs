defmodule Sequent.Against.ConditionsTest do
  @moduledoc "What an answer about two versions may lean on, and what it may not."
  use ExUnit.Case, async: true

  alias Sequent.Against
  alias Sequent.Against.Changes
  alias Sequent.Peer
  alias Sequent.Program
  alias Sequent.Test.FakeEngine
  alias Sequent.Test.Versions

  @moduletag :engine
  @moduletag :soundness

  defp compared(old, new, opts \\ []) do
    {program, opts} = with_runs(old, new, opts)
    edited = Keyword.get(opts, :order, & &1).(Changes.list(program).edited)
    {:ok, answers} = Against.run(program, edited, [jobs: 2] ++ Keyword.delete(opts, :order))
    if opts[:peer], do: Peer.stop(opts[:peer])
    for %{claim: {:same, {_, name, _}}} = answer <- answers, into: %{}, do: {name, answer}
  end

  defp with_runs(old, new, opts) do
    versions = [new: Versions.compile(new), old: Versions.compile(old)]
    program = Program.new(versions)

    if opts[:run?] do
      {:ok, peer} = Peer.start([], [changed: Changes.modules(program)] ++ versions)
      {program, opts |> Keyword.delete(:run?) |> Keyword.put(:peer, peer)}
    else
      {program, opts}
    end
  end

  test "another value of a constant is an edit of each function that uses it" do
    source = fn minute, unused ->
      """
      defmodule Conditions.Clock do
        @minute #{minute}
        @unused #{unused}
        def unused, do: @unused == 0 or true
        def seconds(n) when is_integer(n), do: n * @minute
        def other(n) when is_integer(n), do: n * 2
      end
      """
    end

    assert %{seconds: %{verdict: :refuted}} =
             found = compared(source.(60, 1), source.(61, 1), run?: true)

    assert map_size(found) == 1
    # Written in another way it is the same number, and then nothing was edited.
    assert compared(source.(60, 1), source.("6 * 10", 1)) == %{}
  end

  # Each function calls the next one. Only the last was changed in a way that matters.
  test "one false link in a chain takes the answer from all that lean on it, in any order" do
    names = [:one, :two, :three, :four]

    source = fn wrap, last ->
      functions =
        for {name, next} <- Enum.zip(names, tl(names)),
            do: "def #{name}(x), do: #{wrap.("#{next}(x)")}\n"

      "defmodule Conditions.Chain do\n#{functions}\ndef four(x), do: #{last}\nend"
    end

    old = source.(&"[#{&1}]", "if(x, do: x, else: 0)")

    good =
      source.(
        &"(case #{&1} do found -> [found] end)",
        "(case x do a when a in [nil, false] -> 0; a -> a end)"
      )

    bad = source.(&"(case #{&1} do found -> [found] end)", "if(x == nil, do: 0, else: x)")

    for order <- [
          & &1,
          &Enum.reverse/1,
          &Enum.sort_by(&1, fn {_, name, _} -> :erlang.phash2(name) end)
        ] do
      found = compared(old, good, order: order)
      assert found |> Map.keys() |> Enum.sort() == Enum.sort(names)

      for {name, answer} <- found,
          do: assert({name, answer.verdict, answer.assumptions} == {name, :proved, []})

      found = compared(old, bad, order: order)

      for {name, answer} <- found,
          do: refute({name, answer.verdict, answer.assumptions} == {name, :proved, []})

      assert found.four.verdict == :unknown
      assert found.one.assumptions != []
    end
  end

  test "an edit that needs a `@spec` is the same only as far as that `@spec` is kept" do
    source = fn body, spec ->
      """
      defmodule Conditions.Spec do
        @spec amount(term()) :: integer()
        def amount(x), do: #{spec}

        def shown(x) do
          n = amount(x)
          #{body}
        end
      end
      """
    end

    before = "{:amount, n}"
    now = "if is_integer(n), do: {:amount, n}, else: {:error, n}"

    # It is kept, so nothing is left to name.
    kept = "if(is_integer(x), do: x, else: 0)"

    assert %{shown: %{verdict: :proved, assumptions: []}} =
             compared(source.(before, kept), source.(now, kept))

    # Nobody can tell here whether it is kept.
    hidden = "Process.get(x)"
    assert %{shown: open} = compared(source.(before, hidden), source.(now, hidden))
    refute match?(%{verdict: :proved, assumptions: []}, open)

    if open.verdict == :proved_if,
      do: assert({:spec, {Conditions.Spec, :amount, 1}} in open.assumptions)

    # It is broken, and there is an input that shows it.
    broken = "x"
    assert %{shown: answer} = compared(source.(before, broken), source.(now, broken), run?: true)
    assert %{verdict: :refuted, example: %{outcome: {:returned, {:error, _}}}} = answer
  end

  # The engine says that everything can be different, and names the same value each time.
  test "a difference that an engine made up is not reported" do
    engine =
      FakeEngine.script("""
      while read -r line; do
        case "$line" in
          *check-sat*) echo sat ;;
          *get-value*) echo "((x (I 7)))" ;;
        esac
        case "$line" in
          *echo*) tag=${line#*\\"}; echo "\\"${tag%\\"*}\\"" ;;
        esac
      done
      """)

    old = "defmodule Conditions.Made do\ndef twice(n) when is_integer(n), do: n + n\nend"
    new = "defmodule Conditions.Made do\ndef twice(n) when is_integer(n), do: 2 * n\nend"

    assert %{twice: %{verdict: :unknown, kind: :open, example: nil}} =
             compared(old, new, run?: true, path: engine)

    assert %{twice: %{verdict: :proved}} = compared(old, new, run?: true)
  end

  # Every question uses up its steps. With one question for each way there would be more than ten.
  @tag :tmp_dir
  test "after two questions that were too hard, a function is left open", %{tmp_dir: folder} do
    log = Path.join(folder, "asked")

    engine =
      FakeEngine.script("""
      while read -r line; do
        case "$line" in
          *check-sat*) echo asked >> "#{log}"; echo unknown ;;
          *reason-unknown*) echo "(:reason-unknown resourceout)" ;;
        esac
        case "$line" in
          *echo*) tag=${line#*\\"}; echo "\\"${tag%\\"*}\\"" ;;
        esac
      done
      """)

    old =
      "defmodule Conditions.Hard do\ndef sum(a, b) when is_integer(a) and is_integer(b), do: (a + b) * (a - b)\nend"

    new =
      "defmodule Conditions.Hard do\ndef sum(a, b) when is_integer(a) and is_integer(b), do: a * a - b * b\nend"

    assert %{sum: %{verdict: :unknown, kind: :budget}} = compared(old, new, path: engine, jobs: 1)
    asked = log |> File.read!() |> String.split() |> length()
    # Two ways, each with a simpler question first and a second attempt.
    assert asked <= 8
  end
end
