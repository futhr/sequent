defmodule Sequent.Eval.ConstantFoldingTest do
  use ExUnit.Case, async: true

  alias Sequent.Eval.Call
  alias Sequent.Eval.ConstantFolding
  alias Sequent.Program
  alias Sequent.State
  alias Sequent.Test.Concrete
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

  test "SQ03-R54 declines a private function, because the VM cannot reach it by its name" do
    refute function_exported?(List, :do_insert_at, 3)
    assert :no = fold(List, :do_insert_at, [[], 0, "a"])

    assert {value, %{raised: false, sites: []}} = fold(List, :insert_at, [[], 0, "a"])
    assert {:ok, ["a"]} = Value.literal(value)
  end

  test "SQ03-R54 reads the end of a list like the VM when only the rest is known" do
    for name <- [:insert_at, :replace_at], at <- -3..3 do
      real = apply(List, name, [[:x, 1], at, "a"])
      state = State.new(Program.new(), repeatable: true)
      {x, state} = Concrete.hidden(state, :x)
      {[one, at, text], state} = Enum.map_reduce([1, at, "a"], state, &State.literal(&2, &1))
      {list, state} = State.list(state, [x, one])
      {result, state} = Call.read(state, {:new, List, name, 3}, [list, at, text])

      assert {:known, {:ok, ^real}, []} = Concrete.run(state, result)
      assert Concrete.wrong(state, result, {:ok, real}) == []
    end
  end

  defp fold(module, name, terms) do
    {args, state} = Enum.map_reduce(terms, State.new(Program.new()), &State.literal(&2, &1))
    ConstantFolding.call(state, {:new, module, name, length(args)}, args)
  end
end
