defmodule Sequent.AttackTest do
  @moduledoc """
  False laws from two attempts to make the first prototype prove them. That worked with 120 of the first 223, see R.07.

  Each function in `test/fixtures/attack` whose module ends in `Laws` is one. It should return `true` for everything that its
  `@spec` allows, and `inputs/0` has arguments for which it does not. The compiler has something to say about many of them, so
  they are compiled here and not with the project.
  """
  use ExUnit.Case, async: true

  alias Sequent.Goal
  alias Sequent.Laws
  alias Sequent.Program
  alias Sequent.Runner
  alias Sequent.Types.Form

  @moduletag :engine
  @moduletag :soundness

  # What an answer may depend on: none of these is true.
  @false_assumptions [
    returns: {"One", :down, 1},
    returns: {"Two", :boom, 1},
    returns: {"Two", :grow, 1},
    returns: {"Three", :count_down, 1},
    returns: {"Three", :half, 1},
    returns: {"Five", :digits, 2},
    returns: {"Five", :walk, 2},
    returns: {"Six", :nth, 2},
    returns: {"Review", :each, 1},
    returns: {"Review", :grow, 1},
    returns: {"Review", :ping, 1},
    returns: {"Review", :pong, 1},
    spec: {"Three", :count_down, 1}
  ]

  setup_all do
    # `mix test` turns this off.
    Code.put_compiler_option(:debug_info, true)

    {modules, _} =
      Code.with_diagnostics(fn ->
        for file <- Path.wildcard("test/fixtures/attack/*.ex"),
            module <- Code.compile_file(file),
            do: module
      end)

    laws =
      for {module, _} <- modules,
          function_exported?(module, :inputs, 0),
          {name, arguments} <- module.inputs(),
          do: {module, name, arguments}

    %{program: Program.new(files: Map.new(modules), own: Keyword.keys(modules)), laws: laws}
  end

  test "each of them is false", %{laws: laws} do
    assert length(laws) == 234

    holds =
      for {module, name, arguments} <- laws,
          Runner.run(fn -> apply(module, name, arguments) end, reductions: 200_000) ==
            {:returned, true},
          do: {module, name}

    assert holds == []
  end

  # Nothing is run, so that only the reasoning stands between them and `proved`.
  test "none of them is proved", %{program: program, laws: laws} do
    {:ok, %{answers: answers}} =
      Laws.run(program, Enum.map(laws, &goals(program, &1)), jobs: 4, runs: 0)

    assert length(answers) == length(laws)

    for %{verdict: verdict} = answer <- answers, verdict != :unknown do
      assert {verdict, answer.claim} == {:proved_if, answer.claim}
      assert Enum.any?(answer.assumptions, &(short(&1) in @false_assumptions)), inspect(answer)
    end
  end

  test "random runs refute most of them", %{program: program, laws: laws} do
    {:ok, %{answers: answers}} =
      Laws.run(program, Enum.map(laws, &goals(program, &1)), jobs: 4)

    assert Enum.count(answers, &(&1.verdict == :refuted)) >= 200
    assert Enum.filter(answers, &(&1.verdict == :proved)) == []
  end

  defp short({kind, {module, name, arity}, _}), do: short({kind, {module, name, arity}})

  defp short({kind, {module, name, arity}}),
    do: {kind, {module |> Module.split() |> List.last(), name, arity}}

  # One for each clause of its `@spec`.
  defp goals(program, {module, name, arguments}) do
    function = {:new, module, name, length(arguments)}

    for {types, _, bounds} <- Program.signatures(program, function) do
      scope = Form.scope(:new, module, bounds)

      %Goal{
        claim: {:law, {module, name, length(arguments)}},
        module: module,
        types: Enum.map(types, &{&1, scope}),
        requires: [],
        body: function,
        clauses: Program.clauses(program, function),
        names: for({_, number} <- Enum.with_index(arguments, 1), do: "argument #{number}")
      }
    end
  end
end
