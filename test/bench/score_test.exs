Code.require_file("../../bench/score.exs", __DIR__)

defmodule Sequent.Bench.ScoreTest do
  @moduledoc "What makes a benchmark fail, and what it has to say about a number."
  use ExUnit.Case, async: true

  alias Sequent.Bench.Score
  alias Sequent.Engine.Pinned

  test "a score below its floor is a failure, and one above it is worth a remark" do
    for {set, floor} <- Score.floors() do
      assert Score.failures(set, floor, []) == []
      assert Score.failures(set, floor + 1, []) == []
      assert [text] = Score.failures(set, floor - 1, [])
      assert text =~ "the floor is #{floor}"

      assert Score.check(set, floor) == :ok
      assert {:ok, remark} = Score.check(set, floor + 1)
      assert remark =~ "Raise it"
    end
  end

  test "something false that was proved is a failure, whatever the score is" do
    assert [text] = Score.failures("isaplanner", 86, ["prop_00"])
    assert text =~ "false, and were proved: prop_00"
    assert [_, _] = Score.failures("isaplanner", 0, ["prop_00"])
    # Also in a set without a floor.
    assert [_] = Score.failures("false", 0, ["prop_00"])
    assert Score.failures("false", 0, []) == []
  end

  test "the floors are the ones in the specification" do
    text = File.read!("docs/specs/SQ.12-benchmarks-and-conformance.md")
    %{"isaplanner" => isaplanner, "prod" => prod, "history" => history} = Score.floors()
    assert text =~ "Floors: #{isaplanner} of 86 and #{prod} of 74"
    assert text =~ "Floor: #{history} of 243 are `same`"
  end

  test "a score says what it was measured with" do
    text = Score.heading("TIP prod", "commit 0123", jobs: 3, runs: 0)
    assert text =~ "TIP prod, commit 0123"
    assert text =~ "Sequent #{Application.spec(:sequent, :vsn)}"
    assert text =~ "Elixir #{System.version()}, Erlang/OTP #{System.otp_release()}"
    assert text =~ "cvc5 #{Pinned.version(:cvc5)}, Ethos #{Pinned.version(:ethos)}"
    assert text =~ "0 runs, "
    assert text =~ "3 engines"
    assert text =~ "#{:erlang.system_info(:system_architecture)}"
    # Without options, the usual limits are the ones that count.
    assert Score.heading("TIP prod", "commit 0123") =~ "400 runs, "
  end

  test "times are told as the median, the ninth decile and the slowest" do
    assert Score.times(Enum.shuffle(1..100)) == %{median: 51, ninth: 91, slowest: 100}
    assert Score.times([7]) == %{median: 7, ninth: 7, slowest: 7}
    assert Score.times([]) == %{median: 0, ninth: 0, slowest: 0}
  end
end
