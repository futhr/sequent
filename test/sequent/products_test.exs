defmodule Sequent.ProductsTest do
  use ExUnit.Case, async: true

  alias Sequent.Claim
  alias Sequent.Engine
  alias Sequent.Primitives.Products
  alias Sequent.Program
  alias Sequent.State
  alias Sequent.Term

  @moduletag :engine
  @moduletag :soundness

  setup do
    state = State.new(Program.new())
    {names, state} = Enum.map_reduce(1..3, state, fn _, state -> State.fresh(state, :Int) end)
    %{state: state, names: names}
  end

  # These statements are given to the engine without a proof, so they must hold for all integers.
  test "what is said about products is true", %{state: state, names: [f, a, b]} do
    product = &{:*, [&1, &2]}

    wrong = {:<=, [product.(f, a), product.(f, b)]}

    statements = [
      wrong,
      Products.larger(f, {a, product.(f, a)}, {b, product.(f, b)}),
      Products.larger(f, {a, product.(a, f)}, {b, product.(f, b)}),
      Products.larger(f, {a, product.(f, a)}, {100, product.(f, 100)}),
      Products.larger(f, {100, product.(f, 100)}, {a, product.(a, f)})
    ]

    assert {:ok, [outcome, :proved, :proved, :proved, :proved]} =
             Engine.map(statements, [jobs: 1], &Claim.holds(&2, state, &1))

    assert outcome != :proved
  end

  test "only products of two unknown numbers are looked at", %{state: state, names: [f, a, b]} do
    assert Products.multiplied(state, f, 3) == state
    assert Products.divided(state, f) == state
    assert facts(Products.multiplied(state, f, a)) == []

    both = state |> Products.multiplied(f, a) |> Products.multiplied(b, f)
    assert length(facts(both)) == 2
    assert facts(both) == facts(Products.multiplied(both, f, a))

    # The order in which they come does not matter.
    first = state |> Products.multiplied(f, a) |> Products.divided(100)
    second = state |> Products.divided(100) |> Products.multiplied(f, a)
    assert length(facts(first)) == 4
    assert Enum.sort(facts(first)) == Enum.sort(facts(second))
  end

  defp facts(state), do: for({:fact, _, term} <- state.items, do: Term.print(term))
end
