# Random claims, each compared with the VM and then given to the prover without being tried first.
#
#     MIX_ENV=test mix run bench/generated.exs --seeds 1-300
#     MIX_ENV=test mix run bench/generated.exs --minutes 20             new seeds, until the time is over
#     MIX_ENV=test mix run bench/generated.exs --seeds 148-148 --show   with the code of all that stand out
#     MIX_ENV=test mix run bench/generated.exs --loops --seeds 1-40     laws about functions that call themselves
#     MIX_ENV=test mix run bench/generated.exs --contracts --seeds 1-40 functions with a condition, and those that call them
#     MIX_ENV=test mix run bench/generated.exs --pipelines --seeds 1-40 lists that go through several functions of `Enum`
#     MIX_ENV=test mix run bench/generated.exs --rewrites --seeds 1-40  such functions before and after an edit
#
# Ends with an error if a claim was proved that the VM can break, or if the evaluator and the VM disagree. A claim that holds as
# soon as the optimiser of the compiler is off is shown and counted, and is not an error. A seed always gives the same code, so what
# was found can be looked at again.

defmodule Sequent.Bench.Generated do
  alias Sequent.Test.Generated
  alias Sequent.Test.GeneratedContracts
  alias Sequent.Test.GeneratedLoops
  alias Sequent.Test.GeneratedPipelines
  alias Sequent.Test.GeneratedRewrites

  @count 30
  @batch 100

  # Each of these laws takes much longer.
  @laws 12
  @loops_batch 20
  @pairs 10
  @edits 20

  def main(arguments) do
    {options, []} =
      OptionParser.parse!(arguments,
        strict: [
          seeds: :string,
          minutes: :integer,
          jobs: :integer,
          show: :boolean,
          loops: :boolean,
          contracts: :boolean,
          pipelines: :boolean,
          rewrites: :boolean
        ]
      )

    {:ok, _} = Application.ensure_all_started(:ex_unit)

    batch =
      cond do
        options[:loops] -> &loops/3
        options[:contracts] -> &contracts/3
        options[:pipelines] -> &pipelines/3
        options[:rewrites] -> &rewrites/3
        true -> &batch/3
      end

    totals = options |> batches() |> Enum.reduce(%{}, &batch.(&1, &2, options))
    IO.puts("\n" <> summary(totals))
    if Map.get(totals, :wrong, 0) + Map.get(totals, :misread, 0) > 0, do: System.halt(1)
  end

  defp batches(options) do
    slow? = Enum.any?([:loops, :contracts, :pipelines, :rewrites], &options[&1])
    size = if slow?, do: @loops_batch, else: @batch

    case options[:seeds] do
      nil ->
        first = System.os_time(:second) * 1000
        stop = System.monotonic_time(:second) + 60 * Keyword.get(options, :minutes, 5)

        0
        |> Stream.iterate(&(&1 + size))
        |> Stream.map(&((first + &1)..(first + &1 + size - 1)))
        |> Stream.take_while(fn _ -> System.monotonic_time(:second) < stop end)

      range ->
        [first, last] = range |> String.split("-") |> Enum.map(&String.to_integer/1)
        Stream.chunk_every(first..last, size)
    end
  end

  defp batch(seeds, totals, options) do
    results = Generated.run(seeds, @count, Keyword.take(options, [:jobs]))
    for result <- results, bad?(result) or result.compiler, do: show(result)

    if options[:show] do
      for %{answer: answer} = result <- results, answer not in [:proved, :open], do: show(result)
    end

    added(totals, count(results, Enum.count(seeds)), seeds)
  end

  defp loops(seeds, totals, options) do
    results = GeneratedLoops.run(seeds, @laws, Keyword.take(options, [:jobs]))
    for result <- results, result.wrong, do: show_loop(result)

    counted = %{
      seeds: Enum.count(seeds),
      laws: length(results),
      false: Enum.count(results, &(&1.example != nil)),
      proved: Enum.count(results, &(&1.verdict in [:proved, :proved_if])),
      wrong: Enum.count(results, &(&1.wrong and not &1.compiler)),
      compiler: Enum.count(results, & &1.compiler)
    }

    added(totals, counted, seeds)
  end

  defp pipelines(seeds, totals, options) do
    results = GeneratedPipelines.run(seeds, @count, Keyword.take(options, [:jobs]))

    for %{wrong: true} = result <- results do
      IO.puts(
        "\nWRONG " <>
          inspect(result, limit: 20) <> "\n" <> GeneratedPipelines.source(result, @count)
      )
    end

    counted = %{
      seeds: Enum.count(seeds),
      about_pipelines: length(results),
      false: Enum.count(results, &(&1.example != nil)),
      proved: Enum.count(results, &(&1.verdict == :proved)),
      wrong: Enum.count(results, & &1.wrong)
    }

    added(totals, counted, seeds)
  end

  defp rewrites(seeds, totals, options) do
    results = GeneratedRewrites.run(seeds, @edits, Keyword.take(options, [:jobs]))

    for %{wrong: true} = result <- results do
      IO.puts(
        "\nWRONG " <>
          inspect(result, limit: 20) <> "\n" <> GeneratedRewrites.source(result, @edits)
      )
    end

    counted = %{
      seeds: Enum.count(seeds),
      edits: length(results),
      false: Enum.count(results, &(&1.example != nil)),
      proved: Enum.count(results, &(&1.verdict in [:proved, :proved_if])),
      short: Enum.count(results, &(&1.up_to != nil)),
      wrong: Enum.count(results, & &1.wrong)
    }

    added(totals, counted, seeds)
  end

  defp contracts(seeds, totals, options) do
    results = GeneratedContracts.run(seeds, @pairs, Keyword.take(options, [:jobs]))

    for %{wrong: true} = result <- results do
      IO.puts(
        "\nWRONG " <>
          inspect(result, limit: 20) <> "\n" <> GeneratedContracts.source(result, @pairs)
      )
    end

    counted = %{
      seeds: Enum.count(seeds),
      about_conditions: length(results),
      false: Enum.count(results, &(&1.example != nil)),
      proved: Enum.count(results, &(&1.verdict in [:proved, :proved_if])),
      wrong: Enum.count(results, & &1.wrong)
    }

    added(totals, counted, seeds)
  end

  defp added(totals, counted, seeds) do
    totals = Map.merge(totals, counted, fn _, a, b -> a + b end)
    IO.puts("seeds to #{Enum.max(seeds)}: #{summary(totals)}")
    totals
  end

  defp bad?(result), do: Generated.wrong?(result) or Generated.misread?(result)

  defp count(results, seeds) do
    %{
      seeds: seeds,
      claims: length(results),
      false: Enum.count(results, &(&1.breaks != nil)),
      proved: Enum.count(results, &(&1.answer == :proved)),
      wrong: Enum.count(results, &Generated.wrong?/1),
      misread: Enum.count(results, &Generated.misread?/1),
      compiler: Enum.count(results, & &1.compiler),
      compared: results |> Enum.map(& &1.compared) |> Enum.sum(),
      exact: results |> Enum.map(& &1.exact) |> Enum.sum()
    }
  end

  defp summary(%{laws: laws} = totals) do
    "#{laws} laws about loops, #{totals.false} of them false. #{totals.proved} proved, #{totals.wrong} of them wrongly. " <>
      "#{totals.compiler} miscompiled."
  end

  defp summary(%{about_pipelines: claims} = totals) do
    "#{claims} claims about pipelines, #{totals.false} of them false. #{totals.proved} proved, #{totals.wrong} claims are " <>
      "said to hold and do not."
  end

  defp summary(%{edits: edits} = totals) do
    "#{edits} edited functions, #{totals.false} of them with a difference. #{totals.proved} proved to be the same, " <>
      "#{totals.short} for short lists, #{totals.wrong} of all these wrongly."
  end

  defp summary(%{about_conditions: claims} = totals) do
    "#{claims} claims about functions with conditions, #{totals.false} of them false. #{totals.proved} proved, " <>
      "#{totals.wrong} of them wrongly."
  end

  defp summary(totals) do
    "#{totals.claims} claims, #{totals.false} of them false. #{totals.proved} proved, #{totals.wrong} of them wrongly. " <>
      "#{totals.compared} calls compared, #{totals.exact} known in full, #{totals.misread} claims read differently. " <>
      "#{totals.compiler} miscompiled."
  end

  defp show_loop(result) do
    what =
      if result.compiler,
        do: "Holds only without the optimiser of the compiler",
        else: "PROVED, but false"

    IO.puts("""

    #{what}
    seed #{result.seed}, #{result.law}: #{result.verdict} #{inspect(result.assumptions)}
    does not hold for #{inspect(result.example)}
    #{GeneratedLoops.source(result, @laws)}
    """)
  end

  defp show(result) do
    what =
      cond do
        result.compiler -> "Holds only without the optimiser of the compiler"
        Generated.wrong?(result) -> "PROVED, but false"
        true -> inspect(result.answer, limit: 5, printable_limit: 200)
      end

    IO.puts("""

    #{what}
    seed #{result.seed}, #{result.law}, does not hold for #{inspect(result.breaks)}
    #{Enum.join(result.misread, "\n")}
    #{Generated.source(result, @count)}
    """)
  end
end

Sequent.Bench.Generated.main(System.argv())
