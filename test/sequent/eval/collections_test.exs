defmodule Sequent.Eval.CollectionsTest do
  use ExUnit.Case, async: true

  alias Sequent.Laws
  alias Sequent.Test.Versions

  @moduletag :soundness
  @moduletag :engine

  @source """
  defmodule Batches do
    use Sequent, check: :contracts

    defp labels(n) do
      {pairs, _} = Enum.map_reduce([:tag], n, fn
        key, 0 -> {{key, :zero}, 1}
        _, x -> {{:rest, :other}, x}
      end)
      Map.new(pairs)
    end

    law classified(n :: integer()) do
      labels(n) == if(n == 0, do: %{tag: :zero}, else: %{rest: :other})
    end

    law unconditional(n :: integer()) do
      labels(n) == %{rest: :other}
    end

    law mixed_pair(n :: integer()) do
      labels(n) == if(n == 0, do: %{tag: :zero}, else: %{tag: :other})
    end

    law unequal_sizes(n :: integer()) do
      Enum.sort([{0,n,n},{1,n}]) == [{0,n,n},{1,n}]
    end

    law hidden_branch(n :: integer()) do
      Enum.map_reduce([n], n, fn
        0, _ -> {1,2,3}
        _, x -> {x,x}
      end)
      true
    end

    law compare_key(n :: integer()) do
      Enum.sort_by([1,0], &{n, n, &1}) == [0,1]
    end

    law difference(n :: integer()) do
      Enum.map_reduce([n, n+2], 1, fn x, a -> {x-a,a+x} end) == {[n-1,1],2*n+3}
    end

    law sum_by_key(n :: integer()) do
      {keys, sum} = Enum.map_reduce(%{1 => n, 2 => n+1}, 0, fn {key,v}, a -> {key,a+v} end)
      Enum.sort(keys) == [1,2] and sum == 2*n+1
    end

    law rearrange(n :: integer()) do
      entries = Enum.sort([{0,n,3},{0,n,1}])
      {pairs, count} = Enum.map_reduce(entries, 0, fn
        {_,x,y}, 0 -> {{:head,x+y},1}
        {_,x,y}, i -> {{:tail,x-y},i+1}
      end)
      count == 2 and Map.new(pairs) == %{head: n+1, tail: n-3}
    end

    law by_value(n :: integer()) do
      Enum.sort([{1,n,0},{1,n+1,-1}]) == [{1,n,0},{1,n+1,-1}]
    end

    law empty(n :: integer()) do
      Enum.map_reduce([], n, fn x, a -> {div(1,x),a} end) == {[],n}
    end

    law stale_accumulator(n :: integer()) do
      Enum.map_reduce([n,n+2], 1, fn x, a -> {x-a,a+x} end) == {[n-1,n+1],2*n+3}
    end

    law dropped_result(n :: integer()) do
      Enum.map_reduce([n,n+1], 0, fn x, a -> if x == n, do: {x,a+1}, else: :bad end)
      true
    end

    law fails_late(n :: integer()) do
      Enum.map_reduce([n,n-1], 2, fn x, a -> {x,div(a,x)} end)
      true
    end

    law wrong_order(n :: integer()) do
      Enum.sort([{0,n,3},{0,n,1}]) == [{0,n,3},{0,n,1}]
    end

    law invalid_list(n :: integer()) do
      Enum.map_reduce([1 | n], n, &{&1,&2}) == {[1],n}
    end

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

  @false_laws ~w(
    first missing failing_key bad_count order bad_pair improper short wrong_arity
    unstable backwards stale_accumulator dropped_result fails_late wrong_order
    invalid_list unconditional mixed_pair unequal_sizes hidden_branch
  )a
  @true_laws ~w(
    total behind last tied second_key suffix member difference sum_by_key rearrange
    by_value empty classified compare_key
  )a

  test "SQ03-R50 to SQ03-R53 preserve traversal order and callback results" do
    answers = check(0)
    assert Map.keys(answers) |> Enum.sort() == Enum.sort(@true_laws ++ @false_laws)

    for name <- @true_laws do
      answer = Map.fetch!(answers, name)
      assert match?(%{verdict: :proved, assumptions: []}, answer), inspect({name, answer.verdict})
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
