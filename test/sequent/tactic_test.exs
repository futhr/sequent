defmodule Sequent.TacticTest do
  use ExUnit.Case, async: true

  alias Sequent.Answer
  alias Sequent.ClaimSet
  alias Sequent.Index
  alias Sequent.Laws
  alias Sequent.Report
  alias Sequent.Tactic
  alias Sequent.Test.Versions

  @moduletag :soundness

  @ring """
  defmodule StepAround do
    @behaviour Sequent.Tactic
    @impl true
    def plan(%{arguments: [:xs]}) do
      [Sequent.Tactic.induct([1], 1), Sequent.Tactic.prefixes([[:tick], [:tick, :tick]])]
    end
  end

  defmodule Ring do
    use Sequent, check: :contracts

    def next(:a), do: :b
    def next(:b), do: :c
    def next(:c), do: :a

    def spin([], s), do: s
    def spin([:tick | xs], s), do: spin(xs, next(s))
    def spin([:wait | xs], s), do: spin(xs, s)

    def count([]), do: :a
    def count([:tick | xs]), do: next(count(xs))
    def count([:wait | xs]), do: count(xs)

    law agreement(xs :: [:tick | :wait]), tactics: [StepAround] do
      spin(xs, :a) == count(xs)
    end
  end
  """

  @tag :engine
  test "SQ05-R26 SQ09-R37 a third state needs a longer prefix" do
    {program, answer} = check(@ring)
    refute :code.is_loaded(StepAround)
    assert answer.verdict == :proved
    assert answer.assumptions == []
    assert IO.iodata_to_binary(Report.claim(program, answer)) =~ "StepAround"
    assert %{"tactic" => "StepAround"} = json(program, answer)
    {program, plain} = check(String.replace(@ring, ", tactics: [StepAround]", ""))
    assert plain.verdict == :unknown
    refute Map.has_key?(json(program, plain), "tactic")
  end

  @tag :engine
  test "SQ06-R27 a tactic cannot skip the empty prefix, a transition or a failure" do
    for {old, new} <- [
          {"count([]), do: :a", "count([]), do: :b"},
          {"spin(xs, s)", "spin(xs, :a)"},
          {"next(:c), do: :a", "next(:c), do: raise(ArgumentError)"}
        ] do
      {_, answer} = check(String.replace(@ring, old, new))
      refute answer.verdict in [:proved, :proved_if], inspect(old)
    end
  end

  test "SQ02-R25 SQ06-R27 validate again before reading a proposal" do
    for step <- [
          :proved,
          {:assume, true},
          {:prefixes, [[]]},
          {:prefixes, [[:a | :b]]},
          {:prefixes, [[1, 2, 3, 4, 5]]},
          {:induct, {[0], 1}},
          {:induct, {[1], 3}},
          {:induct, {[1, 1], 1}},
          {:induct, {[2], 1}},
          {:prefixes, [[1.0]]}
        ] do
      refute Tactic.valid?([{StepAround, step}], 1)
    end

    refute Tactic.valid?(List.duplicate({StepAround, {:prefixes, [[0]]}}, 5), 1)
    bad = String.replace(@ring, "Sequent.Tactic.induct([1], 1)", ":proved")
    assert_raise CompileError, ~r/invalid tactic/i, fn -> Versions.compile(bad) end
  after
    :code.purge(StepAround)
    :code.delete(StepAround)
  end

  test "SQ02-R25 changing the compiled plan changes the reviewed digest and leaves runtime code alone" do
    [_, original] = Versions.compile(@ring)
    [_, changed] = Versions.compile(String.replace(@ring, "[:tick, :tick]", "[:tick, :wait]"))
    [_, plain] = Versions.compile(String.replace(@ring, ", tactics: [StepAround]", ""))
    assert {:ok, {Ring, digest}} = :beam_lib.md5(plain)
    assert {:ok, {Ring, ^digest}} = :beam_lib.md5(original)
    assert {:ok, {Ring, ^digest}} = :beam_lib.md5(changed)
    claims = [%Answer{claim: {:law, {Ring, :agreement, 1}}, verdict: :unknown}]
    first = ClaimSet.digest(Index.new([original], [], nil), claims)
    refute first == ClaimSet.digest(Index.new([changed], [], nil), claims)
  end

  @tag :engine
  test "SQ06-R27 symbols outside the alphabet cannot be used as evidence" do
    {_, answer} = check(String.replace(@ring, "[:tick, :tick]", "[:unknown]"))
    assert answer.verdict == :unknown
  end

  defp check(source) do
    program = Versions.single(source, own: [Ring])
    goals = Laws.goals(program, [Ring])
    {:ok, %{answers: [answer]}} = Laws.run(program, goals, jobs: 1, runs: 0)
    {program, answer}
  end

  defp json(program, answer),
    do: program |> Report.JSON.claim(answer) |> IO.iodata_to_binary() |> JSON.decode!()
end
