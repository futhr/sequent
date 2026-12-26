defmodule Sequent.HandedTest do
  use ExUnit.Case, async: true

  alias Sequent.Eval.Handed, as: Rules
  alias Sequent.Program
  alias Sequent.Sweep
  alias Sequent.Test.Handed

  @moduletag :engine
  @moduletag :soundness

  setup_all do
    program = Program.new(own: [Handed])
    {:ok, swept} = Sweep.run(program, Sweep.functions(program, [Handed]), jobs: 4, runs: 0)

    answers =
      for %{claim: {:never_raises, {_, name, _}}} = answer <- swept, do: {"#{name}", answer}

    %{answers: Map.new(answers)}
  end

  defp starting(answers, start),
    do: Enum.filter(answers, fn {name, _} -> String.starts_with?(name, start) end)

  test "a function that is handed on and can break a condition is reported, at the line of the call",
       %{answers: answers} do
    traps = starting(answers, "false_")
    assert length(traps) == 18

    for {name, answer} <- traps do
      assert {name, :unknown, :callee_requires} == {name, answer.verdict, answer.kind}

      assert [%{at: %{module: Handed, line: line}} | _] =
               for(
                 %{reason: {:callee_requires, {Handed, :half, 1}}} = site <- answer.sites,
                 do: site
               )

      assert (line >= answer.line and line <= answer.line + 6) or name == "false_by_another"
    end
  end

  test "one that keeps it is not", %{answers: answers} do
    twins = starting(answers, "true_")
    assert length(twins) == 11

    for {name, answer} <- twins do
      assert {name, true} == {name, answer.verdict in [:proved, :proved_if]}

      assert {name, []} ==
               {name, for(%{reason: {:callee_requires, _}} = site <- answer.sites, do: site)}
    end

    for name <- ~w[true_map true_guarded true_nested true_outside true_result],
        do: assert({name, :proved} == {name, answers[name].verdict})
  end

  # What the function has to return is not said, so each of these is tried. Some calls fail, and by then the function was called.
  @returned [true, [], {:cont, 0}, {:a, 0}, {[], 0}]

  test "library functions give what is said about them" do
    elements = [{:element, 1}, {:element, 2}, {:element, 3}]

    for {{module, name, arity}, {collection, at, gets}} <- Rules.given() do
      calls =
        Enum.flat_map(
          @returned,
          &calls({module, name, arity}, {collection, at}, length(gets), {elements, &1})
        )

      assert {name, true} == {name, calls != []}

      for given <- calls,
          {:element, value} <- Enum.zip(gets, given),
          do: assert({name, true} == {name, value in elements})
    end
  end

  defp calls({module, name, arity} = function, {collection, at}, count, {elements, returned}) do
    me = self()

    note = fn given ->
      send(me, {:called, given})
      returned
    end

    own = if count == 1, do: fn a -> note.([a]) end, else: fn a, b -> note.([a, b]) end

    {arguments, []} =
      Enum.map_reduce(0..(arity - 1), others(function), fn
        ^collection, others -> {elements, others}
        ^at, others -> {own, others}
        _, [other | others] -> {other, others}
      end)

    try do
      apply(module, name, arguments)
    rescue
      _ -> :failed
    catch
      _, _ -> :failed
    end

    noted([])
  end

  defp noted(calls) do
    receive do
      {:called, given} -> noted([given | calls])
    after
      0 -> calls
    end
  end

  defp others({_, _, 2}), do: []
  defp others({Enum, :into, 3}), do: [[]]
  defp others({Enum, :map_every, 3}), do: [1]
  defp others({Enum, :map_join, 3}), do: [","]
  defp others({Enum, :sort_by, 3}), do: [:asc]
  defp others({Enum, :group_by, 3}), do: [& &1]
  defp others({_, _, 3}), do: [0]
  defp others({Enum, _, 4}), do: [&>=/2, fn -> nil end]
end
