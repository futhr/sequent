defmodule Sequent.AssumedTest do
  use ExUnit.Case, async: true

  alias Sequent.Laws
  alias Sequent.Peer
  alias Sequent.Program
  alias Sequent.Test.Assumed
  alias Sequent.Test.Versions

  @moduletag :soundness

  @source """
  defmodule AssumedCalls do
    use Sequent

    @spec raises(integer(), integer()) :: integer()
    def raises(_, _), do: Enum.sum([:a])

    @spec late(non_neg_integer(), integer()) :: integer()
    def late(0, y), do: div(y, 0)
    def late(n, y), do: late(n - 1, y)

    @spec above(pos_integer(), integer()) :: integer()
    def above(n, _) when n > 0, do: n

    @spec needs(integer(), integer()) :: integer()
    @requires n != 0
    def needs(n, y), do: div(y, n)

    @spec returns(integer(), integer()) :: integer()
    def returns(x, y), do: x + y

    def rescued(x, y) do
      raises(x, y)
    rescue
      _ -> false
    end
    def thrown(x, y) do
      throw(returns(x, y))
    catch
      _ -> false
    end
    def deep(x, y) do
      late(abs(x), y)
    rescue
      _ -> false
    end
    def outside(_, y) do
      above(0, y)
    rescue
      _ -> false
    end
    def broken(_, y) do
      needs(0, y)
    rescue
      _ -> false
    end
    def wrong(x, y), do: returns(x, y) == nil
    def early(x, y), do: div(x, 0) + raises(x, y)
    def library(_, y) do
      Enum.sum([y, :a])
    rescue
      _ -> false
    end

    def inside(x, y), do: if(x in y, do: 1, else: 2)
    def loop(x, y), do: for(n <- [x, y], n < 5, do: div(12, n))
    def taken(x, y), do: elem({x}, y)
    def other(x, y), do: elem({x}, 0) + div(x, y)

    law kept(x :: non_neg_integer(), y :: integer()) do
      try do
        late(x, y)
      rescue
        _ -> is_binary(y)
      end
    end
  end
  """

  setup_all do
    [binary] = Versions.compile(@source)
    {:ok, peer} = Peer.start([], new: [binary])
    on_exit(fn -> Peer.stop(peer) end)
    program = Program.new(new: [binary])

    # This makes the twin, which has the conditions.
    {:ok, %{answers: [answer]}} =
      Laws.run(program, Laws.goals(program, [AssumedCalls]), jobs: 1, runs: 0, peer: peer)

    raises? = fn function, caller, arguments ->
      Assumed.raises?(program, peer, function, {AssumedCalls, caller, arguments})
    end

    %{raises?: raises?, answer: answer}
  end

  test "a call that raises is seen, whatever became of the failure", %{raises?: raises?} do
    assert raises?.({AssumedCalls, :raises, 2}, :rescued, [1, 2])
    assert raises?.({AssumedCalls, :late, 2}, :deep, [3, 2])
    assert raises?.({Enum, :sum, 1}, :library, [1, 2])
  end

  test "so is what runs under another name than the answer says", %{raises?: raises?} do
    assert raises?.({Enum, :member?, 2}, :inside, [1, 2])
    refute raises?.({Enum, :member?, 2}, :inside, [1, [2]])
    assert raises?.({Enum, :flat_map, 2}, :loop, [1, 0])
    refute raises?.({Enum, :flat_map, 2}, :loop, [1, 2])
    assert raises?.({:erlang, :element, 2}, :taken, [1, 2])
    refute raises?.({:erlang, :element, 2}, :other, [1, 0])
  end

  test "a function that has no name excuses nothing", %{raises?: raises?} do
    refute raises?.(:function_value, :taken, [1, 2])
  end

  test "a call that is never reached is seen as well", %{raises?: raises?} do
    assert raises?.({AssumedCalls, :raises, 2}, :early, [1, 2])
  end

  # Each of these is an ordinary false proof, and must not be excused.
  test "a function that returned is no excuse", %{raises?: raises?} do
    refute raises?.({AssumedCalls, :returns, 2}, :wrong, [1, 2])
    refute raises?.({AssumedCalls, :returns, 2}, :thrown, [1, 2])
    refute raises?.({Enum, :map, 2}, :library, [1, 2])
  end

  test "neither is one that got what it does not accept", %{raises?: raises?} do
    refute raises?.({AssumedCalls, :above, 2}, :outside, [1, 2])
    refute raises?.({AssumedCalls, :needs, 2}, :broken, [1, 2])
    assert raises?.({AssumedCalls, :late, 2}, :late, [0, 2])
  end

  # The code of a function that calls itself is not followed, so the prover does not know that this one always raises.
  test "a law that rescues is only proved if the function returns", %{answer: answer} do
    assert answer.verdict == :proved_if
    assert answer.assumptions == [{:returns, {AssumedCalls, :late, 2}, nil}]
  end
end
