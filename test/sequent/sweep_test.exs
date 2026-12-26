defmodule Sequent.SweepTest do
  use ExUnit.Case, async: true
  doctest Sequent.Answer

  alias Sequent.Program
  alias Sequent.Runner
  alias Sequent.Sweep
  alias Sequent.Test.Swept

  @moduletag :engine

  setup_all do
    program = Program.new(own: [Swept])
    functions = Sweep.functions(program, [Swept])
    {:ok, answers} = Sweep.run(program, functions, jobs: 4)
    %{program: program, functions: functions, answers: Map.new(answers, &{&1.claim, &1})}
  end

  test "each answer is the one in the name", %{functions: functions, answers: answers} do
    expected = %{
      "sure" => :proved,
      "bad" => :refuted,
      "half" => :proved_if_returns,
      "if" => :proved_if
    }

    for {:new, module, name, arity} <- functions do
      [raises, spec | _] = name |> Atom.to_string() |> String.split("_")
      never_raises = answers[{:never_raises, {module, name, arity}}]
      keeps_spec = answers[{:keeps_spec, {module, name, arity}}]

      if raises == "skip",
        do: assert(never_raises == nil),
        else: assert({name, never_raises.verdict} == {name, expected[raises]})

      assert {name, keeps_spec.verdict} == {name, expected[spec]}
    end
  end

  test "each failing input fails when it is run", %{answers: answers} do
    for {{claim, {module, name, _}}, %{verdict: :refuted, example: example}} <- answers do
      outcome = Runner.run(fn -> apply(module, name, example.arguments) end, describe: true)
      assert {name, outcome} == {name, example.outcome}

      if claim == :never_raises,
        do: assert({:raised, _, _} = outcome),
        else: assert({:returned, _} = outcome)
    end
  end
end
