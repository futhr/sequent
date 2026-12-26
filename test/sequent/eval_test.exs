defmodule Sequent.EvalTest do
  use ExUnit.Case, async: true

  alias Sequent.Eval.Call
  alias Sequent.Program
  alias Sequent.State
  alias Sequent.Test.Concrete
  alias Sequent.Test.Language
  alias Sequent.Test.World
  alias Sequent.Value

  @values [
    0,
    1,
    -1,
    2,
    3,
    255,
    256,
    10,
    1.0,
    0.0,
    -0.0,
    2.5,
    -7,
    nil,
    true,
    false,
    :a,
    :name,
    "",
    "a",
    "abc",
    "ab",
    "a,b",
    "12",
    "é",
    <<255>>,
    <<2, 7, 8, 9>>,
    [],
    [1],
    [1, 2],
    [2, 1.0, nil],
    [:a, :a, :b],
    [1 | 2],
    [[1], []],
    [{:ok, 1}, :b, {:ok, 2}],
    [name: 3],
    [name: nil, other: 1],
    [{:name}],
    [true, false],
    [nil, true],
    [:fail, 1],
    [1, :fail],
    [1, 1, 1],
    ["x", :y, 3],
    {},
    {1},
    {1, 2},
    {2, 2},
    {:ok, 1},
    {:ok, nil},
    {:error, :no},
    {1, 2, 3},
    %{},
    %{name: 1},
    %{name: nil},
    %{1 => 2},
    %{name: %{first: 1}},
    %{"name" => 2, name: 3},
    %{other: 1},
    :fail,
    {:give, 5}
  ]

  # These read a value in a way that the evaluator leaves open, whatever the argument is.
  @structs [
    %Language.Point{},
    %Language.Point{x: 1, y: [1]},
    %{__struct__: :odd},
    %{__struct__: 1}
  ]

  # With known arguments the real library functions are run. With hidden ones the models are used, and more stays open.
  for {how, read, share} <- [{"known", :literal, 0.85}, {"hidden", :hidden, 0.6}] do
    test "a function read with #{how} arguments does what the VM does" do
      program = Program.new(unread: [World])

      results =
        for {name, 1} <- Enum.sort(Program.exports(program, :new, Language)),
            Program.defined?(program, {:new, Language, name, 1}),
            value <- @values ++ @structs do
          real = World.watch(fn -> apply(Language, name, [value]) end)
          state = State.new(program, repeatable: true)
          {argument, state} = argument(unquote(read), state, value)
          {result, state} = Call.read(state, {:new, Language, name, 1}, [argument])
          check(name, value, real, Concrete.run(state, result))
        end

      wrong = for {:wrong, text} <- results, do: text
      assert wrong == [], Enum.join(wrong, "\n")

      exact = Enum.count(results, &(&1 == :exact))
      # If this number drops, the evaluator has become weaker.
      assert exact / length(results) > unquote(share), "only #{exact} of #{length(results)}"
    end
  end

  defp argument(:literal, state, value), do: State.literal(state, value)
  defp argument(:hidden, state, value), do: Concrete.hidden(state, value)

  # What is known has to be right. What is not known is allowed to be anything.
  defp check(_, _, {result, asked}, {:known, result, asked}), do: :exact
  defp check(name, _, _, {:open, _}), do: {:open, name}

  defp check(name, value, real, {:known, result, asked}) do
    {:wrong,
     "#{name}(#{inspect(value)}): the VM gives #{inspect(real)}, read as #{inspect({result, asked})}"}
  end

  test "values keep what is known about them" do
    program = Program.new()

    for value <- @values do
      {read, _} = State.literal(State.new(program), value)
      assert Value.literal(read) === {:ok, value}
    end
  end
end
