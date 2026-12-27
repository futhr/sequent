defmodule Sequent.Eval.ConstantFoldingTest do
  use ExUnit.Case, async: true

  alias Sequent.Eval.ConstantFolding
  alias Sequent.Program
  alias Sequent.State
  alias Sequent.Value

  @moduletag :soundness

  test "SQ03-R20 declines a call outside the allowlist even when every argument is known" do
    assert :no = fold(:erlang, :self, [])
    assert :no = fold(String.Chars, :to_string, [[65]])
  end

  test "SQ03-R36 leaves arithmetic affected by the compiler to the symbolic model" do
    assert :no = fold(:erlang, :div, [1.5, 1])
    assert :no = fold(:erlang, :+, [0, -0.0])
  end

  test "SQ03-R12 and SQ03-R13 leave symbolic and oversized arguments alone" do
    state = State.new(Program.new())
    unknown = Value.new({:I, [{:x, 0}]})
    assert :no = ConstantFolding.call(state, {:new, :erlang, :abs, 1}, [unknown])
    assert :no = fold(:erlang, :abs, [Integer.pow(2, 512)])
  end

  test "SQ03-R12 distinguishes a known VM error from a successful call" do
    assert_raise ArithmeticError, fn -> apply(:erlang, :div, [3, 0]) end

    assert {_, %{raised: true, sites: [%{reason: {:raises, {:erlang, :div, 2}}}]}} =
             fold(:erlang, :div, [3, 0])

    assert {value, %{raised: false, sites: []}} = fold(:erlang, :div, [3, 2])
    assert {:ok, 1} = Value.literal(value)
  end

  defp fold(module, name, terms) do
    {args, state} = Enum.map_reduce(terms, State.new(Program.new()), &State.literal(&2, &1))
    ConstantFolding.call(state, {:new, module, name, length(args)}, args)
  end
end
