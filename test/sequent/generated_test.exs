defmodule Sequent.GeneratedTest do
  use ExUnit.Case, async: true

  alias Sequent.Test.Generated
  alias Sequent.Test.GeneratedContracts
  alias Sequent.Test.GeneratedLoops
  alias Sequent.Test.GeneratedPipelines
  alias Sequent.Test.GeneratedRewrites
  alias Sequent.Test.RandomRewrites

  @moduletag :soundness

  # The same claims in every run. `bench/generated.exs` takes new ones.
  @seeds [148 | Enum.to_list(1..11)]
  @count 30

  test "no random claim is proved that the VM can break, and both read each of them in the same way" do
    results = Generated.run(@seeds, @count)
    shown = &(inspect(&1, limit: 8) <> "\n" <> Generated.source(&1, @count))

    assert for(result <- results, Generated.wrong?(result), do: shown.(result)) == []
    assert for(result <- results, Generated.misread?(result), do: shown.(result)) == []

    # Without these numbers a prover that knows nothing would pass, and a generator that only writes nonsense as well.
    claims = length(results)
    assert claims >= 330
    assert Enum.count(results, &(&1.breaks != nil)) > claims / 3
    assert Enum.count(results, &(&1.answer == :proved)) > claims / 3

    exact = results |> Enum.map(& &1.exact) |> Enum.sum()
    assert exact > 0.95 * 12 * claims
  end

  # In the last seed, two proofs take for granted that a function returns which raises. One law rescues that, and the other one ends
  # before it calls the function.
  test "no law about random loops is proved that a run breaks" do
    results = GeneratedLoops.run([2, 7, 8, 10, 20, 1_798_551_428_221], 12)

    assert for(
             %{wrong: true} = result <- results,
             do: inspect(result, limit: 8) <> "\n" <> GeneratedLoops.source(result, 12)
           ) == []

    assert length(results) >= 48
    assert Enum.count(results, &(&1.example != nil)) > length(results) / 4
    assert Enum.count(results, &(&1.verdict == :proved)) > length(results) / 4
  end

  test "nothing is said about random functions with conditions that a run breaks" do
    results = GeneratedContracts.run([9, 38, 62, 66], 10)
    shown = &(inspect(&1, limit: 8) <> "\n" <> GeneratedContracts.source(&1, 10))
    assert for(%{wrong: true} = result <- results, do: shown.(result)) == []

    assert length(results) >= 120
    assert Enum.count(results, &(&1.example != nil)) > length(results) / 4
    assert Enum.count(results, &(&1.verdict in [:proved, :proved_if])) > length(results) / 3
  end

  # The first three seeds are those with a false proof, before that was repaired.
  test "nothing is said about random pipelines that a run breaks" do
    results = GeneratedPipelines.run([131, 336, 407, 1], 30)
    shown = &(inspect(&1, limit: 8) <> "\n" <> GeneratedPipelines.source(&1, 30))
    assert for(%{wrong: true} = result <- results, do: shown.(result)) == []

    assert length(results) == 240
    assert Enum.count(results, &(&1.example != nil)) > length(results) / 10
    assert Enum.count(results, &(&1.verdict == :proved)) > length(results) / 4
  end

  test "both versions of a random pipeline are code, also when a step has a pipe of its own" do
    modules = for seed <- 1..200, do: RandomRewrites.modules(Example, seed, 20)

    for module <- modules,
        side <- [:old, :new],
        do: assert({:ok, _} = Code.string_to_quoted(module[side]))

    # Seen in this many modules, so the step is not left out to get there.
    nested = "|> elem(0) end)"
    assert Enum.count(modules, &(&1.old =~ nested and &1.new =~ nested)) > 100
  end

  test "no random edit is called harmless when a run shows a difference" do
    results = GeneratedRewrites.run(1..5, 20)
    shown = &(inspect(&1, limit: 8) <> "\n" <> GeneratedRewrites.source(&1, 20))
    assert for(%{wrong: true} = result <- results, do: shown.(result)) == []

    assert length(results) >= 70
    assert Enum.count(results, &(&1.example != nil)) > length(results) / 5
    assert Enum.count(results, &(&1.verdict == :proved)) > length(results) / 4
  end
end
