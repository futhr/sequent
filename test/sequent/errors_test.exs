defmodule Sequent.ErrorsTest do
  use ExUnit.Case, async: true

  alias Sequent.Contract
  alias Sequent.Program
  alias Sequent.Runner
  alias Sequent.Sweep
  alias Sequent.Test.Raising

  doctest Sequent.Errors

  @moduletag :engine
  @moduletag :soundness

  setup_all do
    program = Program.new(own: [Raising, Raising.Refused, Raising.Disguised])
    functions = Sweep.functions(program, [Raising])

    [run, only_proved] =
      for runs <- [400, 0] do
        {:ok, answers} = Sweep.run(program, functions, jobs: 4, runs: runs)
        Map.new(answers, fn %{claim: {kind, {_, name, _}}} = answer -> {{kind, name}, answer} end)
      end

    %{program: program, run: run, only_proved: only_proved}
  end

  defp named(answers, start) do
    for {{:never_raises, name}, answer} <- answers,
        String.starts_with?("#{name}", start),
        into: %{},
        do: {name, answer.verdict}
  end

  test "a function that raises only what it says is proved", context do
    for answers <- [context.run, context.only_proved] do
      verdicts = named(answers, "true_")
      assert map_size(verdicts) == 11
      assert Enum.reject(verdicts, fn {_, verdict} -> verdict == :proved end) == []

      # The `@spec` is about results, and no exception that is meant speaks against it.
      for {name, _} <- verdicts,
          do: assert({name, answers[{:keeps_spec, name}].verdict} == {name, :proved})
    end
  end

  test "no other exception goes by", context do
    for answers <- [context.run, context.only_proved] do
      verdicts = named(answers, "false_")
      assert map_size(verdicts) == 8
      assert Enum.filter(verdicts, fn {_, verdict} -> verdict == :proved end) == []
    end

    # With runs, those that fail often enough are found.
    for name <- [:false_disguised, :false_order, :false_division, :false_library],
        do: assert({name, context.run[{:never_raises, name}].verdict} == {name, :refuted})

    refute Map.values(context.only_proved) |> Enum.any?(&(&1.verdict == :refuted))
  end

  test "what counts as a failure was raised in a real call, and was not meant", context do
    for {{:never_raises, name}, %{verdict: :refuted} = answer} <- context.run do
      %{arguments: arguments, outcome: {:raised, kind, text} = outcome} = answer.example
      meant = Contract.raises(context.program, {:new, Raising, name, length(arguments)})

      assert Runner.run(fn -> apply(Raising, name, arguments) end, describe: true) == outcome
      refute kind == :error and Enum.any?(meant, &String.starts_with?(text, inspect(&1) <> ":"))
    end
  end

  test "a name that ends in ! says that the function may raise", context do
    refute is_map_key(context.run, {:never_raises, :fetch!})
    assert context.run[{:keeps_spec, :fetch!}].verdict == :proved
    assert context.run[{:keeps_spec, :wrong!}].verdict == :refuted
    refute context.only_proved[{:keeps_spec, :wrong!}].verdict == :proved
  end

  # The table in `Sequent.Errors` is about the language, so it is compared with what the VM does.
  test "each kind of failure raises the exception that the table has for it", context do
    for {name, arguments, exception} <-
          [
            true_text: {[0], ArgumentError},
            true_two: {[%{}, :a], KeyError},
            true_division: {[1, 0], ArithmeticError},
            true_clause: {[0], FunctionClauseError},
            true_case: {[2], CaseClauseError},
            true_cond: {[0], CondClauseError},
            true_match: {[[]], MatchError},
            true_plain: {[4711], RuntimeError},
            true_disguised: {[0], ArgumentError}
          ]
          |> Enum.map(fn {name, {arguments, exception}} -> {name, arguments, exception} end) do
      assert {:raised, :error, %^exception{}} =
               Runner.run(fn -> apply(Raising, name, arguments) end)

      assert exception in Contract.raises(
               context.program,
               {:new, Raising, name, length(arguments)}
             )
    end
  end
end
