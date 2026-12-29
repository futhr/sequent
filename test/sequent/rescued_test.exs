defmodule Sequent.RescuedTest do
  use ExUnit.Case, async: true

  alias Sequent.Laws
  alias Sequent.Peer
  alias Sequent.Program
  alias Sequent.Sweep
  alias Sequent.Test.Assumed
  alias Sequent.Test.Rescued
  alias Sequent.Twin

  @moduletag :engine
  @moduletag :soundness

  # The first answers come from reasoning alone. The second ones show what is really wrong.
  setup_all do
    program = Program.new(own: [Rescued])
    {:ok, peer} = Peer.start(["_build/test/lib/sequent/ebin"])
    on_exit(fn -> Peer.stop(peer) end)

    goals = Laws.goals(program, [Rescued])
    bodies = for [goal | _] <- goals, into: %{}, do: {goal.claim, elem(goal.body, 2)}
    {:ok, %{answers: asked}} = Laws.run(program, goals, jobs: 4, runs: 0, peer: peer)
    {:ok, %{answers: tried}} = Laws.run(program, goals, jobs: 4, runs: 400, peer: peer)

    functions = Sweep.functions(program, [Rescued])
    {:ok, swept} = Sweep.run(program, functions, jobs: 4, runs: 0, peer: peer)

    laws =
      for {%{claim: {:law, {_, name, _}}} = answer, trial} <- Enum.zip(asked, tried),
          do: {name, answer, trial.example}

    raises? = fn function, claim, arguments ->
      call = {Twin.of(program, Rescued), bodies[claim], arguments}
      Assumed.raises?(program, peer, function, call)
    end

    %{laws: laws, raises?: raises?, swept: swept}
  end

  defp named(laws, start),
    do: for({name, _, _} = law <- laws, String.starts_with?("#{name}", start), do: law)

  test "SQ06-R28 no false law is proved, and a condition that it names is wrong", context do
    laws = named(context.laws, "false_")
    assert length(laws) == 14
    assert for({name, %{verdict: :proved}, _} <- laws, do: name) == []

    # The input that breaks the last one is too rare for random runs.
    broken = for {_, _, example} = law when example != nil <- laws, do: law
    assert length(broken) == 13

    for {name, %{verdict: :proved_if} = answer, example} <- broken do
      functions = for {:returns, function, _} <- answer.assumptions, do: function
      assert functions != [], "#{name} names no function"

      assert Enum.any?(functions, &context.raises?.(&1, answer.claim, example.arguments)),
             "#{name}"
    end
  end

  test "SQ06-R28 the same laws about functions that return are proved", %{laws: laws} do
    assert [_, _, _] = laws = named(laws, "true_")
    assert for({name, %{verdict: verdict}, _} when verdict != :proved <- laws, do: name) == []
  end

  test "SQ06-R28 a function that raises is never found to return", %{swept: swept} do
    returns =
      for %{claim: {:never_raises, {_, name, _}}, verdict: verdict} <- swept,
          verdict in [:proved, :proved_if],
          do: name

    assert Enum.sort(returns) == [:down, :each, :strict]
  end
end
