defmodule Sequent.TrialTest do
  use ExUnit.Case, async: true

  alias Sequent.Laws
  alias Sequent.Peer
  alias Sequent.Program
  alias Sequent.Sweep
  alias Sequent.Test.BrokenLaws
  alias Sequent.Twin

  @moduletag :engine

  setup_all do
    {:ok, peer} = Peer.start([BrokenLaws |> :code.which() |> Path.dirname()])
    on_exit(fn -> Peer.stop(peer) end)
    program = Program.new(own: [BrokenLaws])
    opts = [jobs: 4, peer: peer]
    {:ok, %{answers: written}} = Laws.run(program, Laws.goals(program, [BrokenLaws]), opts)
    {:ok, swept} = Sweep.run(program, Sweep.functions(program, [BrokenLaws]), opts)

    %{
      written:
        for(%{claim: {_, {_, name, _}}} = answer <- written, into: %{}, do: {name, answer}),
      swept:
        for(
          %{claim: {kind, {_, name, _}}} = answer <- swept,
          into: %{},
          do: {{kind, name}, answer}
        )
    }
  end

  test "each false law comes back with a small call that breaks it", %{written: written} do
    false_ones = for {name, answer} <- written, "false_" <> _ <- ["#{name}"], do: {name, answer}
    assert length(false_ones) == 11
    assert [] == for({name, %{verdict: verdict}} when verdict != :refuted <- false_ones, do: name)
    examples = Map.new(false_ones, fn {name, answer} -> {name, answer.example} end)

    assert %{arguments: [0], outcome: {:raised, :error, "ArithmeticError" <> _}} =
             examples.false_raises

    assert %{arguments: [0], outcome: {:returned, 4}} = examples.false_not_a_boolean
    assert %{arguments: [5], outcome: {:returned, false}} = examples.false_private
    assert %{arguments: [25]} = examples.false_required
    assert %{arguments: [[0, 0, 0, 0, 0, 0, 0]]} = examples.false_late

    assert %{arguments: [0], outcome: {:returned, 0}, judged: {:returned, false}} =
             examples.false_ensures

    assert %{arguments: [0, zero]} = examples.false_equal
    assert zero == 0
    assert %{arguments: [[_], function]} = examples.false_function
    assert is_function(function, 1)
  end

  test "what lies outside of a condition refutes nothing", %{written: written, swept: swept} do
    assert %{verdict: :proved} = written.true_ensures
    assert %{verdict: :proved, runs: %{tried: tried}} = swept[{:never_raises, :true_part}]
    assert tried > 100
    assert %{verdict: :refuted, example: %{arguments: [101]}} = swept[{:keeps_spec, :false_part}]
    assert %{verdict: :unknown, kind: :empty_requires} = written.nothing_passes
    assert %{verdict: :unknown, kind: :empty_requires} = swept[{:never_raises, :nothing_passes}]
  end

  test "a law with an effect is neither run nor proved", %{written: written} do
    assert %{verdict: :unknown, kind: :unsupported, detail: {System, :get_env, 1}, runs: nil} =
             written.effect
  end

  test "what is trusted is not proved, but it is run", %{written: written, swept: swept} do
    assert %{verdict: :refuted, example: %{arguments: [-1]}} = written.trusted_wrongly
    trusted = [{:trusted, {BrokenLaws, :trusted, 1}}]
    assert %{verdict: :proved_if, assumptions: ^trusted, runs: %{tried: 400}} = written.trusted
    assert %{verdict: :proved_if, assumptions: ^trusted} = swept[{:never_raises, :trusted}]
  end

  test "the twin is a module of its own and answers like the original" do
    {:ok, {twin, binary}} = Twin.build(Program.beam(Program.new(), BrokenLaws))
    assert twin != BrokenLaws
    assert [^twin] = Twin.load([{twin, binary}])
    assert twin.double(4) == 8
    assert twin.true_ensures(3) == BrokenLaws.true_ensures(3)
    refute function_exported?(BrokenLaws, :double, 1)
    assert :error == Twin.build("not a module")
    assert :error == Twin.build(Program.beam(Program.new(), :lists))
  end
end
