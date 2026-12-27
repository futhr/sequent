defmodule Sequent.Eval.MasksTest do
  use ExUnit.Case, async: true

  alias Sequent.Laws
  alias Sequent.Primitives
  alias Sequent.Program
  alias Sequent.State
  alias Sequent.Test.Concrete
  alias Sequent.Test.Versions
  alias Sequent.Test.World

  @moduletag :soundness

  @source """
  defmodule Parity do
    use Sequent, check: :contracts

    law signed(n :: integer()) do
      Bitwise.band(n, 1) == rem(n, 2)
    end

    law floats(n :: float()) do
      Bitwise.band(0, n) == 0
    end

    law low(n :: integer()) do
      Bitwise.band(1, n) == abs(rem(n, 2))
    end

    law odd(n :: integer()) do
      Bitwise.bor(n, 1) == n + 1 - abs(rem(n, 2))
    end

    law masks(n :: integer()) do
      Bitwise.band(0, n) == 0 and Bitwise.band(n, -1) == n and
        Bitwise.bor(n, 0) == n and Bitwise.bor(-1, n) == -1 and
        Bitwise.bor(n, n) == n and Bitwise.band(n, n) == n
    end
  end
  """

  test "each mask agrees with the VM on hidden values in both orders" do
    initial = State.new(Program.new(), repeatable: true)
    large = Bitwise.bsl(1, 256) + 1

    inputs = [
      -large,
      large,
      1.0,
      nil,
      "",
      <<1::3>>,
      [],
      [1],
      [1 | 2],
      {},
      %{},
      %URI{},
      self(),
      &abs/1
    ]

    for input <- inputs ++ Enum.to_list(-32..32),
        mask <- [-1, 0, 1],
        name <- [:band, :bor],
        first <- [true, false] do
      {x, state} = Concrete.hidden(initial, input)
      {y, state} = State.literal(state, mask)
      args = if first, do: [x, y], else: [y, x]
      {value, state} = Primitives.call(state, {:erlang, name, 2}, args)

      {expected, _} = World.watch(fn -> apply(:erlang, name, [input, mask]) end)

      # The concrete interpreter leaves opaque literals without a known type.
      case Concrete.run(state, value) do
        {:open, :raised} ->
          assert is_function(input) or is_pid(input) or
                   (is_bitstring(input) and not is_binary(input))

          assert expected == :raise

        answer ->
          assert answer == {:known, expected, []}
      end
    end
  end

  @tag :engine
  test "SQ03-R18 masks keep the low bit and require two integers" do
    refute Bitwise.band(-3, 1) == rem(-3, 2)
    assert_raise ArithmeticError, fn -> apply(Bitwise, :band, [0, 1.0]) end

    program = Versions.single(@source, own: [Parity])
    {:ok, %{answers: answers}} = Laws.run(program, Laws.goals(program, [Parity]), runs: 0)
    by_name = Map.new(answers, fn %{claim: {:law, {Parity, name, 1}}} = a -> {name, a} end)
    refute by_name.signed.verdict == :proved
    refute by_name.floats.verdict == :proved

    for name <- [:masks, :low, :odd] do
      assert %{verdict: :proved, assumptions: []} = Map.fetch!(by_name, name)
    end
  end
end
