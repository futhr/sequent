defmodule Sequent.Eval.CollectionsTest do
  use ExUnit.Case, async: true

  alias Sequent.Laws
  alias Sequent.Test.Versions

  @moduletag :soundness
  @moduletag :engine

  @source """
  defmodule Batches do
    use Sequent, check: :contracts

    law total(n :: integer()) do
      entries = Enum.map(%{1 => n, 2 => n+1}, fn {key, value} -> {key, value-key} end)
      Enum.sum_by(entries, &elem(&1,1)) == 2*(n-1)
    end

    law behind(n :: integer()) do
      Enum.all?([false, n], fn x -> x and div(1, n) end) == false
    end

    law last(n :: integer()) do
      Map.new([n, n+1], &{:same, &1}) == %{same: n+1}
    end

    law first(n :: integer()) do
      Map.new([n, n+1], &{:same, &1}) == %{same: n}
    end

    law tied(n :: integer()) do
      Enum.sort_by([:b, :a], fn _ -> n end) == [:b,:a]
    end

    law second_key(n :: integer()) do
      Enum.sort_by(["z","a"], &{n, &1}) == ["a","z"]
    end

    law suffix(n :: integer()) do
      Enum.take([:a,:b], n) == cond do
        n == 0 -> []
        n == 1 -> [:a]
        n == -1 -> [:b]
        true -> [:a,:b]
      end
    end

    law member(n :: integer()) do
      selected = [1,2] |> Enum.take(n) |> MapSet.new(&(&1 + 1))
      MapSet.member?(selected, 3) == (n >= 2 or n < 0)
    end

    law missing(n :: integer()) do
      Enum.take([:a,:b], n) != [:b]
    end

    law failing_key(n :: integer()) do
      Enum.sort_by([n], &div(1, &1)) == [n]
    end

    law bad_count(n :: integer() | nil) do
      is_list(Enum.take([:a], n))
    end

    law bad_pair(n :: integer()) do
      is_map(Map.new([n, n+1], fn x -> if x > n, do: x, else: {:a, x} end))
    end

    law improper(n :: integer()) do
      Enum.map([n | n], &(&1+1)) == [n+1]
    end

    law short(n :: integer()) do
      Enum.all?([true, false], fn x -> x or div(1, n) end)
    end

    law wrong_arity(n :: integer()) do
      Enum.map([n], fn a, b -> a + b end) == [n]
    end

    law unstable(n :: integer()) do
      Enum.sort_by([n, n+1], fn _ -> n end) == [n+1, n]
    end

    law backwards(n :: integer()) do
      Enum.sort_by([n, -n], &{abs(&1), &1}) == [n, -n]
    end

    law order(n :: integer()) do
      Enum.map(%{1 => n, 2 => n+1}, &elem(&1,1)) == [n+1,n]
    end
  end
  """

  @false_laws ~w(first missing failing_key bad_count order bad_pair improper short wrong_arity unstable backwards)a

  test "SQ03-R50 and SQ03-R51 keep each entry and every possible length" do
    answers = check(0)

    for name <- ~w(total behind last tied second_key suffix member)a do
      assert %{verdict: :proved, assumptions: []} = Map.fetch!(answers, name),
             inspect({name, answers[name].verdict})
    end

    for name <- @false_laws do
      refute Map.fetch!(answers, name).verdict in [:proved, :proved_if], inspect(name)
    end
  end

  test "the BEAM rejects the false twins" do
    answers = check(400)

    for name <- @false_laws do
      assert %{verdict: :refuted} = Map.fetch!(answers, name),
             inspect({name, answers[name].verdict})
    end
  end

  defp check(runs) do
    program = Versions.single(@source, own: [Batches])

    {:ok, %{answers: answers}} =
      Laws.run(program, Laws.goals(program, [Batches]), jobs: 1, runs: runs)

    Map.new(answers, fn %{claim: {:law, {Batches, name, _}}} = a -> {name, a} end)
  end
end
