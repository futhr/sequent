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

  test "a question holds what the claim can reach, and nothing else", %{state: state} = context do
    [a, b, c] = context.names
    {sum, state} = State.name(state, {:+, [a, 1]}, :Int)
    {other, state} = State.name(state, {:+, [b, 1]}, :Int)

    state =
      state
      |> State.fact({:>=, [a, 10]})
      |> State.fact({:>=, [other, 20]})
      |> State.fact({:>=, [c, 30]})

    question = &IO.iodata_to_binary(Problem.holds(state, &1).text)

    text = question.({:>=, [sum, 11]})
    for part <- ["(+ x0 1)", "(>= x0 10)"], do: assert(text =~ part)
    for part <- ["(+ x1 1)", " 20)", " 30)"], do: refute(text =~ part)

    # What is needed for one part of a claim is there although the other part does without.
    both = question.(Term.all([{:>=, [sum, 11]}, {:>=, [other, 20]}]))
    for part <- ["(+ x0 1)", "(>= x0 10)", "(+ x1 1)", " 20)"], do: assert(both =~ part)
    refute both =~ " 30)"
  end

  test "SQ04-R17 follows a named condition but skips unrelated arithmetic", context do
    [a, b, c] = context.names
    condition = Term.all([{:>=, [a, 0]}, {:=, [b, {:+, [a, 1]}]}])
    {name, state} = State.name(context.state, condition, :Bool)
    assert name == {:x, 3}
    state = state |> State.fact(name) |> State.fact({:>=, [{:*, [c, c]}, 0]})

    problem = Problem.holds(state, {:>, [b, 0]})
    assert problem.simpler == nil
    assert problem.reference == problem.text
    text = IO.iodata_to_binary(problem.text)
    refute text =~ "x2"

    assert String.ends_with?(text, """
           (declare-fun x0 () Int)
           (declare-fun x1 () Int)
           (define-fun x3 () Bool (and (>= x0 0) (= x1 (+ x0 1))))
           (assert x3)
           (assert (not (> x1 0)))
           (check-sat)
           """)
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
