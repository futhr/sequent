defmodule Sequent.SilentTest do
  use ExUnit.Case, async: true

  alias Sequent.Laws
  alias Sequent.Program
  alias Sequent.Report
  alias Sequent.Sweep
  alias Sequent.Test.Silent

  @moduletag :engine
  @moduletag :soundness

  setup_all do
    program = Program.new(own: [Silent])
    {:ok, swept} = Sweep.run(program, Sweep.functions(program, [Silent]), jobs: 2)
    {:ok, %{answers: laws}} = Laws.run(program, Laws.goals(program, [Silent]), jobs: 2)
    %{answers: Map.new(swept ++ laws, &{&1.claim, &1})}
  end

  test "a result that never comes keeps no promise", %{answers: answers} do
    for claim <- [:keeps_spec, :ensures] do
      assert %{verdict: :unknown, kind: :never_returns} = answers[{claim, {Silent, :later, 1}}]
    end
  end

  test "`no_return()` is kept by a function that never returns", %{answers: answers} do
    assert %{verdict: :proved} = answers[{:keeps_spec, {Silent, :stop, 1}}]
    refute is_map_key(answers, {:never_raises, {Silent, :stop, 1}})
  end

  test "a function that returned in no run is not taken for one that never does", context do
    for claim <- [:keeps_spec, :ensures] do
      answer = context.answers[{claim, {Silent, :rare, 1}}]
      assert answer.kind != :never_returns
      assert answer.verdict != :refuted
    end
  end

  # "400 inputs passed" would be wrong: not one of them was judged.
  test "the report says that no call returned", %{answers: answers} do
    answer = answers[{:ensures, {Silent, :rare, 1}}]
    text = [own: [Silent]] |> Program.new() |> Report.claim(answer) |> IO.iodata_to_binary()
    assert text =~ "It was run with 400 inputs, and none of these calls returned."
    refute text =~ "passed"
  end

  test "it can still be leaned on", %{answers: answers} do
    assert %{verdict: :proved} = answers[{:never_raises, {Silent, :careful, 1}}]
    assert %{verdict: :proved} = answers[{:keeps_spec, {Silent, :careful, 1}}]
  end
end
