defmodule Sequent.ShapesTest do
  use ExUnit.Case, async: true

  alias Sequent.Program
  alias Sequent.Sweep
  alias Sequent.Test.Shapes
  alias Sequent.Types.Form

  @moduletag :engine
  @moduletag :soundness

  # Nothing is run here, so that only the reasoning stands between a trap and `proved`.
  setup_all do
    program = Program.new(own: [Shapes])
    {:ok, answers} = Sweep.run(program, Sweep.functions(program, [Shapes]), jobs: 4, runs: 0)

    %{
      program: program,
      answers: for(%{claim: {:keeps_spec, {_, name, _}}} = a <- answers, do: {name, a.verdict})
    }
  end

  defp named(answers, start),
    do: Enum.filter(answers, fn {name, _} -> String.starts_with?("#{name}", start) end)

  test "a value with a wrong part is never said to fit", %{answers: answers} do
    traps = named(answers, "trap_")
    assert length(traps) == 10

    assert [] ==
             for({_, verdict} = trap when verdict not in [:unknown, :refuted] <- traps, do: trap)
  end

  test "a value with the right parts fits, at any depth", %{answers: answers} do
    assert [] ==
             for(
               {_, verdict} = found when verdict != :proved <- named(answers, "fits_"),
               do: found
             )
  end

  test "types that differ only far inside have different keys", %{program: program} do
    keys =
      for name <- [:fits_deep, :trap_deep] do
        [{_, result, bounds}] = Program.signatures(program, {:new, Shapes, name, 1})
        Form.key(program, {result, Form.scope(:new, Shapes, bounds)})
      end

    assert keys == Enum.uniq(keys)

    nest = fn form ->
      Enum.reduce(1..6, {:form, form}, fn _, inner -> {:form, {:list, inner, false}} end)
    end

    refute Form.key(program, nest.({:integer, 0, nil})) ==
             Form.key(program, nest.({:integer, nil, nil}))
  end
end
