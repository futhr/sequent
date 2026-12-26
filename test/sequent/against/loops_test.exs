defmodule Sequent.Against.LoopsTest do
  use ExUnit.Case, async: true

  alias Sequent.Against
  alias Sequent.Against.Changes
  alias Sequent.Peer
  alias Sequent.Program
  alias Sequent.Test.Rewrites
  alias Sequent.Test.Versions

  @moduletag :soundness

  setup_all do
    sources = Rewrites.sources(Rewritten)
    versions = Map.new(sources, fn {side, source} -> {side, Versions.compile(source)} end)
    program = Program.new(Map.to_list(versions))
    edited = Changes.list(program).edited
    modules = Changes.modules(program)
    {:ok, peer} = Peer.start([], [changed: modules] ++ Map.to_list(versions))

    {:ok, unseen} = Against.run(program, edited, jobs: 4)
    {:ok, seen} = Against.run(program, edited, jobs: 4, peer: peer)
    Peer.stop(peer)

    by_name = &Map.new(&1, fn %{claim: {:same, {_, name, _}}} = answer -> {name, answer} end)
    %{unseen: by_name.(unseen), seen: by_name.(seen)}
  end

  test "list code that was written in another way is the same", %{unseen: answers} do
    for name <- Rewrites.names(:same) do
      assert %{verdict: :proved, assumptions: []} = answers[name], "#{name}"
    end
  end

  test "a loop that collects something stays open, but is the same for short lists", context do
    for name <- Rewrites.names(:collecting), answers <- [context.unseen, context.seen] do
      assert %{verdict: :unknown, up_to: 4} = answers[name], "#{name}"
    end
  end

  test "a mistake is never taken for the same", %{unseen: answers} do
    for name <- Rewrites.names(:different),
        do: assert(%{verdict: :unknown, example: nil} = answers[name], "#{name}")
  end

  test "a mistake is shown with the smallest list for which it matters", %{seen: answers} do
    shown =
      for name <- Rewrites.names(:different), into: %{} do
        assert %{verdict: :refuted, example: %{arguments: [list]}} = answers[name], "#{name}"
        {name, list}
      end

    # No random list has these.
    assert shown.b_rare_value == [48_213]
    assert [a, b] = shown.b_rare_pair
    assert a == b + 7_001
  end
end
