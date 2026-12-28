defmodule Sequent.PrefixTest do
  use ExUnit.Case, async: true

  alias Sequent.Engine.Session
  alias Sequent.Induction.Prefix
  alias Sequent.Laws
  alias Sequent.Program
  alias Sequent.Test.Switches
  alias Sequent.Test.Versions

  @moduletag :engine
  @moduletag :soundness

  # SQ05-R25, SQ06-R26
  test "the witnesses exercise different failures on the VM" do
    assert Switches.parity([:mark, :pulse])
    assert Switches.missed([:mark, :pulse]) == :dark
    assert_raise ArgumentError, fn -> Switches.broken([:pulse, :mark]) end
    refute Switches.late([1, 1, 1, 1, 1])
    assert_raise FunctionClauseError, fn -> Switches.lamp([7], :dark) end
  end

  test "an arbitrary number of pulses agrees with parity, including a dark start" do
    program = Program.new(own: [Switches])
    goals = Laws.goals(program, [Switches])
    {:ok, %{answers: answers}} = Laws.run(program, goals, jobs: 1, runs: 0)
    verdicts = Map.new(answers, fn %{claim: {:law, {_, name, 1}}, verdict: v} -> {name, v} end)

    assert Map.keys(verdicts) |> Enum.sort() == [
             :agrees,
             :extra,
             :later,
             :lost_pulse,
             :unused_failure,
             :wrong_base
           ]

    for {name, verdict} <- Map.delete(verdicts, :agrees),
        do: assert(verdict in [:unknown, :refuted], inspect({name, verdict}))

    assert verdicts.agrees == :proved
  end

  test "a precondition, a missing base or an incomplete alphabet rules out this induction" do
    program =
      Versions.single(
        """
        defmodule Restricted do
          use Sequent, check: :contracts
          law restricted(xs :: [0 | 1]), requires: xs != [] do
            xs == xs
          end
          law no_base(xs :: [0, ...]), do: xs == xs
          law too_many(xs :: [0 | 1 | 2 | 3 | 4 | 5 | 6]), do: xs == xs
          law mixed(xs :: [0 | binary()]), do: xs == xs
        end
        """,
        own: [Restricted]
      )

    goals = Laws.goals(program, [Restricted])
    assert length(goals) == 4
    {:ok, session} = Session.new()

    try do
      for goal <- goals do
        assert {:open, ^session} = Prefix.prove(program, goal, session, [])
      end
    after
      Session.stop(session)
    end
  end
end
