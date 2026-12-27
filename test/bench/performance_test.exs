Code.require_file("../../bench/performance.exs", __DIR__)

defmodule Sequent.Bench.PerformanceTest do
  @moduledoc "Checks the fixed workload and the Markdown page that ships with the guides."
  use ExUnit.Case, async: true

  alias Sequent.Bench.Performance

  @tag :engine
  test "SQ12-R12 runs every stage and checks the true and false bounds" do
    Performance.with_jobs(fn local, distributed ->
      jobs = local ++ distributed
      page = File.read!("guides/benchmarks.md")
      assert length(jobs) == 11

      for {name, run} <- jobs do
        assert page =~ "| #{name} |"
        run.()
      end
    end)
  end

  test "SQ12-R13 reports allocation only for work inside the calling process" do
    page = File.read!("guides/benchmarks.md")
    rows = Regex.scan(~r/^\| ([^|]+) \| [1-9]\d* \| [1-9]\d* B \|$/m, page)

    assert Enum.map(rows, &List.last/1) == [
             "Read the BEAM",
             "Evaluate available/1",
             "Build the bound",
             "Build the 100-step sum",
             "Digest reviewed claims",
             "Digest with one pinned module"
           ]
  end

  test "SQ12-R12 publishes all timings and their context in HexDocs" do
    path = "guides/benchmarks.md"

    assert path in Mix.Project.config()[:docs].()[:extras]

    page = File.read!(path)

    for label <- ["Sequent", "Benchee", "Elixir", "OTP", "cvc5", "Ethos", "steps", "mix bench"],
        do: assert(page =~ label)

    assert page =~ "| Stage | Samples | Median | P90 | Slowest |"
    rows = Regex.scan(~r/^\| [^|]+ \| [1-9]\d* \| (?:[\d.]+ (?:µs|ms) \| ?){3}$/m, page)
    assert length(rows) == 11
  end
end
