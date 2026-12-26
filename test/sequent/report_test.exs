defmodule Sequent.ReportTest do
  use ExUnit.Case, async: true

  alias Sequent.Answer
  alias Sequent.Check
  alias Sequent.Program
  alias Sequent.Report
  alias Sequent.Test.Everyday
  alias Sequent.Test.Required
  alias Sequent.Test.Versions

  defp text(changes) do
    answer = %Answer{claim: {:ensures, {Card, :issue, 1}}, verdict: :unknown, kind: :open}
    Program.new() |> Report.claim(struct!(answer, changes)) |> IO.iodata_to_binary()
  end

  defp after_runs(tried, returned, stopped),
    do: text(runs: %{tried: tried, returned: returned, stopped: stopped})

  test "says what became of the calls that did not return" do
    assert after_runs(400, 400, 0) =~ "Not a failure: 400 inputs passed.\n"

    raised = after_runs(400, 398, 0)
    assert raised =~ "398 inputs passed.\n"
    assert raised =~ "With 2 other inputs the call raised.\n"
    refute raised =~ "stopped"

    stopped = after_runs(400, 398, 2)
    assert stopped =~ "2 calls were stopped. They took too many steps or too much memory.\n"
    refute stopped =~ "raised"

    both = after_runs(400, 390, 1)
    assert both =~ "With 9 other inputs the call raised.\n"
    assert both =~ "1 call was stopped. It took too many steps or too much memory.\n"

    assert after_runs(400, 0, 400) =~ "none of these calls returned.\n"
  end

  @moduletag :engine

  test "tells everything about a module, in words and as JSON" do
    program = Program.new(own: [Everyday])
    {:ok, answers} = Check.run(program, [Everyday], jobs: 4)
    claims = Enum.map_join(answers, "\n", &Report.claim(program, &1))

    for text <- [
          "proved     law more_costs_more in Sequent.Test.Everyday",
          "refuted    Sequent.Test.Everyday.dearest/1 never raises",
          "Sequent.Test.Everyday.dearest([])\n    raised Enum.EmptyError",
          "Enum.min_max_by/2 at test/support/everyday.ex:"
        ],
        do: assert(claims =~ text)

    summary = answers |> Report.summary() |> IO.iodata_to_binary()

    assert summary =~ """
           laws                2 proved
           keeps its @ensures  1 proved
           never raises        2 proved, 1 proved_if, 1 refuted
           keeps its @spec     2 proved, 1 proved_if, 1 unknown
           """

    assert summary =~ "Not understood, and part of an unknown:\n     1  Enum.min_max_by/2"

    [refuted] = for %{verdict: :refuted} = answer <- answers, do: answer
    fields = program |> Report.json(refuted) |> IO.iodata_to_binary() |> JSON.decode!()

    assert %{
             "claim" => "never_raises",
             "function" => "Sequent.Test.Everyday.dearest/1",
             "verdict" => "refuted",
             "file" => "test/support/everyday.ex",
             "example" => %{"call" => "Sequent.Test.Everyday.dearest([])"}
           } = fields
  end

  @leaning """
  defmodule Leaning do
    use Sequent

    @ensures result >= 0
    @spec up([integer()]) :: integer()
    def up([]), do: 0
    def up([x | xs]), do: x * x + up(xs)

    law above(xs :: [integer()]), do: up(xs) + 1 > 0

    @spec raw(integer()) :: iodata()
    def raw(n), do: [<<n::16>>, "x" | Process.get(:x)]

    @spec found(term()) :: integer()
    def found(x), do: Leaning.Other.one(x) + String.to_integer(Process.get(:k))
  end

  defmodule Leaning.Other do
    @spec one(term()) :: integer()
    def one(x), do: Process.get(x)
  end
  """

  test "names what an answer rests on, and what could not be checked" do
    program = Versions.single(@leaning, own: [Leaning, Leaning.Other])
    {:ok, answers} = Check.run(program, [Leaning], jobs: 4)

    [above, found, raw, up] =
      for claim <- [
            {:law, {Leaning, :above, 1}},
            {:keeps_spec, {Leaning, :found, 1}},
            {:keeps_spec, {Leaning, :raw, 1}},
            {:ensures, {Leaning, :up, 1}}
          ],
          do: Enum.find(answers, &(&1.claim == claim))

    explain = &(program |> Report.explain(&1) |> IO.iodata_to_binary())
    json = &(program |> Report.json(&1) |> IO.iodata_to_binary() |> JSON.decode!())

    assert explain.(above) =~ """
             The proof uses this, which is proved too:
               Leaning.up/1 keeps its @ensures
           """

    assert "Leaning.up/1 keeps its @ensures" in json.(above)["leans_on"]
    # Nor does the short form say this, because nobody has to do anything about it.
    refute program |> Report.claim(above) |> IO.iodata_to_binary() =~ "uses this"
    # A step of an induction leans on the step before.
    assert %{"verdict" => "proved", "leans_on" => []} = json.(up)

    assert found.verdict == :proved_if_returns

    assert program |> Report.claim(found) |> IO.iodata_to_binary() =~
             "It holds whenever the call returns, if Leaning.Other.one/1 keeps its @spec.\n"

    assert explain.(found) =~ "  if Leaning.Other.one/1 keeps its @spec\n"

    assert explain.(raw) =~ """
             This part of the result type cannot be checked for this code:
               iolist()
           """

    assert %{"kind" => "not_checkable", "not_checked" => ["iolist()" | _]} = json.(raw)
  end

  test "names the calls of functions with a condition that nobody checks" do
    program = Program.new(own: [Required])
    calls = Check.unchecked(program, [Required])
    text = calls |> Report.unchecked() |> IO.iodata_to_binary()
    assert text =~ "Sequent.Test.Required.share/2 from "
    assert Report.unchecked([]) == []
  end

  test "names each thing that an answer leans on" do
    at = %{module: Card, line: 7, inside: nil, side: :new}

    text =
      text(
        verdict: :proved_if,
        kind: nil,
        assumptions: [
          {:spec, {Card, :clean, 1}},
          {:ensures, {Card, :clean, 1}},
          {:returns, {Card, :clean, 1}, at},
          {:walk, {Enum, :sum, 1}, at}
        ]
      )

    assert text =~ "if Card.clean/1 keeps its @spec\n"
    assert text =~ "and Card.clean/1 keeps its @ensures\n"
    assert text =~ "and Card.clean/1 returns"
    assert text =~ "and the value that Enum.sum/1 goes through has no effects of its own\n"
  end
end
