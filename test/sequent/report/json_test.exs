defmodule Sequent.Report.JSONTest do
  @moduledoc "Checks the JSON records a CI client reads under SQ09-R10 and SQ09-R20."
  use ExUnit.Case, async: true

  alias Sequent.Answer
  alias Sequent.Engine.Pinned
  alias Sequent.Program
  alias Sequent.Report
  alias Sequent.Test.Versions

  test "accepting an unresolved claim adds a reason and keeps the original verdict" do
    program = Program.new()
    answer = %Answer{claim: {:ensures, {Rates, :fee, 1}}, verdict: :unknown, kind: :open}
    reason = "The fee schedule comes from the bank."

    record = one(Report.JSON.claim(program, answer))

    assert %{
             "function" => "Rates.fee/1",
             "verdict" => "unknown",
             "kind" => "open",
             "accepted" => nil
           } = record

    assert one(Report.json(program, answer)) == record
    assert one(Report.json(program, answer, reason)) == %{record | "accepted" => reason}
  end

  test "a setup error with embedded newlines is a single terminal record" do
    message = ["missing ", "checker\n", "run setup"]

    assert one(Report.json_stopped(:setup, message)) == %{
             "claim" => "run",
             "exit_code" => 3,
             "kind" => "setup",
             "message" => "missing checker\nrun setup",
             "verdict" => "aborted"
           }
  end

  test "a summary counts repeated verdicts and names the tools that produced them" do
    answers =
      for {name, verdict} <- [debit: :proved, transfer: :unknown, credit: :proved] do
        %Answer{claim: {:never_raises, {Balance, name, 1}}, verdict: verdict}
      end

    summary = one(Report.json_run(%{exit_code: 2, runs: 40}, answers))

    assert %{
             "claim" => "run",
             "exit_code" => 2,
             "runs" => 40,
             "verdicts" => %{"proved" => 2, "unknown" => 1}
           } = summary

    assert summary["engine"] == "cvc5 #{Pinned.version(:cvc5)}"
    assert summary["checker"] == "ethos #{Pinned.version(:ethos)}"
    assert summary["elixir"] == System.version()
    assert summary["otp"] == System.otp_release()
    assert summary["sequent"] == to_string(Application.spec(:sequent, :vsn))
  end

  test "a model mismatch keeps the real call and the model result in separate fields" do
    entry = %{function: {Rates, :fee, 1}, model: {RatesModel, :fee, 1}, line: 7}
    example = %{arguments: [3], outcome: {:returned, 15}, before: {:returned, 12}}

    assert %{
             "result" => "differ",
             "example" => %{
               "call" => "Rates.fee(3)",
               "outcome" => "returned 15",
               "model" => "returned 12"
             },
             "line" => 7
           } = one(Report.json_model({entry, {:differ, example}}))

    assert %{"result" => "agree", "runs" => 17, "example" => nil} =
             one(Report.json_model({entry, {:agree, 17}}))

    assert %{"result" => "not_run", "runs" => nil, "example" => nil} =
             one(Report.json_model({entry, {:not_run, nil}}))
  end

  test "a result inferred from a typespec has no executable source line" do
    source = %{text: ":gone", from: {Stock, :find, 1}, file: "lib/stock.ex", line: 8, by: :code}

    place = %{
      function: {Order, :buy, 1},
      kind: :missing,
      form: :case,
      file: "lib/order.ex",
      line: 4,
      results: [source, %{source | by: :only_spec, text: ":busy"}]
    }

    assert %{
             "kind" => "missing_answer",
             "experimental" => true,
             "results" => [
               %{"says" => "code", "result" => ":gone", "line" => 8},
               %{"says" => "spec", "result" => ":busy", "line" => nil}
             ]
           } = one(Report.json_unhandled(place))
  end

  test "a removed function and an unreadable module get distinct records and verdicts" do
    old = Versions.compile("defmodule OldRates do\n  def fee(x), do: x\nend")
    program = Program.new(old: old, own: [OldRates])

    changes = %{
      added: [],
      edited: [],
      removed: [{OldRates, :fee, 1}],
      specs: [],
      unreadable: [Tax]
    }

    assert [
             %{
               "verdict" => "refuted",
               "kind" => "removed",
               "function" => "OldRates.fee/1",
               "file" => "lib/example.ex"
             },
             %{"verdict" => "unknown", "kind" => "unreadable", "module" => "Tax"}
           ] = lines(Report.json_changes(program, changes))

    assert %{
             "claim" => "readable",
             "kind" => "unsupported",
             "verdict" => "unknown",
             "module" => "Tax",
             "message" => "The compiled module does not hold its code."
           } =
             one(Report.json_unread({Tax, "lib/tax.ex", :no_debug_info}))
  end

  defp one(output) do
    [record] = lines(output)
    record
  end

  defp lines(output) do
    {"", records} = output |> IO.iodata_to_binary() |> String.split("\n") |> List.pop_at(-1)
    Enum.map(records, &JSON.decode!/1)
  end
end
