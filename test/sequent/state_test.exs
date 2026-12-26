defmodule Sequent.StateTest do
  use ExUnit.Case, async: true

  alias Sequent.Program
  alias Sequent.State
  alias Sequent.Term
  alias Sequent.Value

  setup do
    %{state: State.new(Program.new(), repeatable: true)}
  end

  defp literal!(state, term), do: state |> State.literal(term) |> elem(0)

  test "different literals have different terms, and equal ones the same", %{state: state} do
    terms = [
      1,
      1.0,
      "1",
      :"1",
      ~c"1",
      0.0,
      -0.0,
      [],
      {},
      %{},
      nil,
      false,
      {1},
      [1],
      %{1 => 1},
      %{1.0 => 1}
    ]

    {values, _} = Enum.map_reduce(terms, state, &State.literal(&2, &1))

    for {a, i} <- Enum.with_index(values),
        {b, j} <- Enum.with_index(values),
        i < j,
        do: refute(Value.same(a, b) == true)

    {again, _} = State.literal(state, {1, "a", 2.5})
    assert again == literal!(state, {1, "a", 2.5})
  end

  test "joined texts do not depend on how they were joined", %{state: state} do
    {x, state} = State.fresh(state, :V)
    x = Value.new(x)
    {a, state} = State.literal(state, "a")
    {b, state} = State.literal(state, "b")

    {xa, state} = State.text(state, [x, a])
    {left, state} = State.text(state, [xa, b])
    {ab, state} = State.text(state, [a, b])
    {right, state} = State.text(state, [x, ab])
    assert left.term == right.term
    assert Value.literal(ab) == {:ok, "ab"}
    {alone, _} = State.text(state, [literal!(state, ""), x])
    assert alone == x
  end

  test "nothing is asked after a failure", %{state: state} do
    {_, _, once} = State.effect(state, :read, [])
    assert once.history != state.history

    failed = State.raise_if(state, true, :no_match)
    {_, _, after_failure} = State.effect(failed, :read, [])
    assert after_failure.history == state.history
  end

  test "a branch keeps its variables, its failures and its questions apart", %{state: state} do
    {condition, state} = State.fresh(state, :Bool)
    one = literal!(state, 1)

    {_, after_branch} =
      State.branch(
        state,
        condition,
        fn inner -> {one, inner |> State.bind(%{x: one}) |> State.raise_if(true, :no_match)} end,
        fn inner -> {one, inner} end
      )

    assert after_branch.env == state.env
    assert after_branch.raised == condition
    assert [%{when: ^condition, reason: :no_match}] = after_branch.sites
  end

  test "a decision that is made reads one side only", %{state: state} do
    never = fn _ -> flunk("this side cannot be reached") end
    assert {:yes, _} = State.branch(state, true, &{:yes, &1}, never)
    assert {:no, _} = State.branch(state, false, never, &{:no, &1})
  end

  test "functions with the same text from two places are told apart", %{state: state} do
    make = fn state, place ->
      State.function(state, :text, place, [], {:capture, {:new, M, :f, 0}}, 0)
    end

    {first, state} = make.(state, 1)
    {second, state} = make.(state, 2)
    {again, state} = make.(state, 1)
    assert first.term == again.term
    refute Value.same(first, second) == true

    # The other version has its own places. The first of them behaves like the first here.
    {other, _} = make.(%{state | side: :old}, 7)
    assert other.term == first.term
  end

  test "steps run out" do
    state = State.new(Program.new(), fuel: 1)
    assert catch_throw(state |> State.step() |> State.step()) == {:sequent, :out_of_fuel}
  end

  test "a condition that is known needs no name", %{state: state} do
    assert {%Value{known: {:literal, true}}, ^state} = State.boolean(state, true)
    {condition, state} = State.fresh(state, :Bool)
    {value, _} = State.boolean(state, condition)
    assert Value.condition(value) == condition
    assert Value.truthy(value) == condition
    assert Value.same(value, literal!(state, false)) == Term.negate(condition)
    assert Value.same(value, literal!(state, nil)) == false
  end

  # Written out, this value has four million parts. It takes up a few lines, because its parts are shared.
  test "calls are told apart without walking through what is known about their arguments" do
    shared =
      Enum.reduce(1..22, Value.new({:x, 0}), fn number, value ->
        Value.new({:x, number}, {:cons, value, value})
      end)

    calls =
      for number <- 1..40,
          do: %{function: {:new, A, :b, 2}, arguments: [Value.new(number), shared], raises: false}

    state = State.new(Program.new())
    {time, state} = :timer.tc(fn -> State.note_calls(state, calls ++ calls) end, :millisecond)
    assert length(state.calls) == 40
    assert time < 1_000
  end

  test "inside a branch its condition is known, and so are the parts of it, but only there", %{
    state: state
  } do
    # Long enough to get a name.
    parts = for name <- [:a, :b, :c, :d], do: {:is_int, [{:first, [name]}]}

    {_, state} =
      State.branch(
        state,
        Term.all(parts),
        fn state ->
          for part <- parts, do: assert({part, State.known_here?(state, part)} == {part, true})
          {Value.new(:N), state}
        end,
        fn state ->
          for part <- parts, do: refute(State.known_here?(state, part))
          {Value.new(:N), state}
        end
      )

    for part <- parts, do: refute(State.known_here?(state, part))
  end
end
