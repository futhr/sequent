defmodule Sequent.Primitives.MembersTest do
  use ExUnit.Case, async: true

  alias Sequent.Check
  alias Sequent.Eval.Call
  alias Sequent.Program
  alias Sequent.State
  alias Sequent.Sweep
  alias Sequent.Test.Concrete
  alias Sequent.Test.Members
  alias Sequent.Test.World

  @moduletag :soundness

  # Only the kind of struct is known, as it is when code says `low..high`.
  defp struct(state, module, fields) do
    {name, state} = State.literal(state, :__struct__)
    {module, state} = State.literal(state, module)

    {fields, state} =
      Enum.map_reduce(fields, state, fn {key, value}, state ->
        {key, state} = State.literal(state, key)
        {value, state} = Concrete.hidden(state, value)
        {{key, value}, state}
      end)

    State.map(state, [{name, module} | fields])
  end

  defp check(state, {module, name, arity} = function, arguments, real) do
    {value, state} = Call.named(state, {:new, module, name, arity}, arguments)
    {expected, []} = World.watch(fn -> apply(module, name, real) end)

    case Concrete.run(state, value) do
      {:known, read, []} ->
        assert {function, real, read} == {function, real, expected}
        :known

      {:open, _} ->
        {function, real}
    end
  end

  test "a range with unknown bounds answers like a real one" do
    state = State.new(Program.new(), repeatable: true)

    results =
      for first <- -3..3, last <- -3..3, step <- [-3, -2, -1, 1, 2, 3] do
        real = Range.new(first, last, step)
        {range, state} = struct(state, Range, first: first, last: last, step: step)

        members =
          for value <- [-4, -3, -1, 0, 1, 2, 3, 4, 1.0, nil, :a, ""] do
            {hidden, state} = Concrete.hidden(state, value)

            [
              check(state, {Enum, :member?, 2}, [range, hidden], [real, value]),
              function_exported?(Enum, :__in__, 2) and
                check(state, {Enum, :__in__, 2}, [hidden, range], [value, real])
            ]
          end

        [check(state, {Enum, :count, 1}, [range], [real]) | members]
      end

    assert results |> List.flatten() |> Enum.uniq() |> Enum.sort() |> List.delete(false) ==
             [:known]
  end

  test "`Range.new/2` gives the range that Elixir makes, or fails like it" do
    state = State.new(Program.new(), repeatable: true)

    {results, _} =
      Code.with_diagnostics(fn ->
        for first <- [-2, 0, 3, 1.0, nil], last <- [-2, 0, 3, 1.0, nil] do
          {values, state} = Enum.map_reduce([first, last], state, &Concrete.hidden(&2, &1))
          check(state, {Range, :new, 2}, values, [first, last])
        end
      end)

    assert Enum.uniq(results) == [:known]
  end

  test "a set of which only the kind is known answers like a real one" do
    state = State.new(Program.new(), repeatable: true)

    results =
      for real <- [MapSet.new(), MapSet.new([1]), MapSet.new([1.0, :a, nil]), MapSet.new([[1]])],
          value <- [1, 1.0, 0, nil, :a, [1], ""] do
        {set, state} = struct(state, MapSet, map: real.map)
        {hidden, state} = Concrete.hidden(state, value)

        [
          for(
            name <- [:member?, :put, :delete],
            do: check(state, {MapSet, name, 2}, [set, hidden], [real, value])
          ),
          check(state, {Enum, :member?, 2}, [set, hidden], [real, value])
        ]
      end

    assert results |> List.flatten() |> Enum.uniq() == [:known]
  end

  @tag :engine
  test "laws about them are settled, and none of the false ones is proved" do
    {:ok, answers} = Check.run(Program.new(own: [Members]), [Members], jobs: 4)
    laws = for %{claim: {:law, {_, name, _}}} = answer <- answers, do: {"#{name}", answer.verdict}
    assert length(laws) == 20

    for {name, verdict} <- laws do
      expected = if String.starts_with?(name, "true_"), do: :proved, else: :refuted
      assert {name, verdict} == {name, expected}
    end

    assert [:proved] =
             for(%{claim: {:ensures, _}} = answer <- answers, do: answer.verdict) |> Enum.uniq()
  end

  @tag :engine
  test "functions that take one never raise and keep their `@spec`" do
    program = Program.new(own: [Members])
    {:ok, answers} = Sweep.run(program, Sweep.functions(program, [Members]), jobs: 4)
    assert length(answers) == 8
    assert Enum.reject(answers, &(&1.verdict == :proved)) == []
  end
end
