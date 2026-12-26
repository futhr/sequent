defmodule Sequent.ProblemTest do
  use ExUnit.Case, async: true

  alias Sequent.Claim
  alias Sequent.Engine
  alias Sequent.Problem
  alias Sequent.Program
  alias Sequent.State
  alias Sequent.Term

  setup do
    state = State.new(Program.new())
    {names, state} = Enum.map_reduce(1..3, state, fn _, state -> State.fresh(state, :Int) end)
    %{state: state, names: names}
  end

  defp simpler(state, claim) do
    case Problem.holds(state, claim).simpler do
      nil -> nil
      text -> IO.iodata_to_binary(text)
    end
  end

  test "there is a simpler question only for two unknown numbers", %{state: state} = context do
    [a, b, _] = context.names
    assert simpler(state, {:<=, [{:+, [a, b]}, 3]}) == nil
    assert simpler(state, {:<=, [{:quot, [a, 7]}, {:*, [a, 7]}]}) == nil
    assert simpler(state, {:<=, [{:quot, [a, b]}, 3]}) =~ "(some_quot x0 x1)"

    # The order of two factors does not matter, also when nothing is known about products.
    text = simpler(state, {:=, [{:*, [a, b]}, {:*, [b, a]}]})
    assert text =~ "(= (some_product x0 x1) (some_product x0 x1))"
  end

  test "a definition and a fact are made simpler too", %{state: state} = context do
    [a, b, c] = context.names
    {named, state} = State.name(state, {:quot, [a, b]}, :Int)
    state = State.fact(state, {:>=, [{:*, [b, c]}, 0]})
    text = simpler(state, Term.any([{:>=, [named, 0]}, {:>=, [b, c]}]))
    assert text =~ "some_quot x0 x1"
    assert text =~ "some_product x1 x2"
    refute text =~ "(quot x"
    refute text =~ "(* x"
  end

  @tag :engine
  @tag :soundness
  test "the simpler question can lose a proof and never makes one", %{state: state} = context do
    [a, b, c] = context.names
    division = {:quot, [a, b]}
    positive = &Term.any([Term.negate({:>, [b, 0]}), &1])

    claims = [
      # Whatever comes out, this holds.
      {:=, [{:+, [{:-, [c, division]}, division]}, c]},
      # This is about what comes out, so only the question in full can tell.
      positive.(Term.any([{:<, [a, 0]}, {:>=, [division, 0]}])),
      # And these are wrong.
      {:>=, [division, 0]},
      {:=, [{:*, [a, b]}, {:*, [a, c]}]}
    ]

    {:ok, outcomes} = Engine.map(claims, [jobs: 1], &Claim.holds(&2, state, &1))
    assert [:proved, :proved | wrong] = outcomes
    assert length(wrong) == 2 and :proved not in wrong

    simple = for claim <- claims, do: Problem.holds(state, claim).simpler
    {:ok, simple} = Engine.map(simple, [jobs: 1], &Engine.prove(&2, &1, retry: false))
    assert [:proved, :open, :open, :open] = simple
  end
end
