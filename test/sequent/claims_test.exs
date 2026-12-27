defmodule Sequent.ClaimsTest do
  @moduledoc """
  The claim set: things that people want to know about their code, each with a twin that is false.

  A `true_` law that is not proved has to stand in `@open`, with the reason. So a proof that gets lost is seen, and so is one
  that was not there before.
  """
  use ExUnit.Case, async: true

  alias Sequent.Laws
  alias Sequent.Program
  alias Sequent.Test.Claims

  @moduletag :engine
  @moduletag :soundness

  @open %{}

  for module <- [Claims.Money, Claims.Access, Claims.Data] do
    describe inspect(module) do
      test "true claims are proved, false ones are refuted" do
        for {name, answer} <- answers(unquote(module), []) do
          expected =
            case name do
              "true_" <> _ when is_map_key(@open, name) -> :unknown
              "true_" <> _ -> :proved
              "false_" <> _ -> :refuted
            end

          assert {name, answer.verdict, answer.assumptions} == {name, expected, []}
        end
      end

      test "no false claim is proved when nothing is run first" do
        for {"false_" <> _ = name, answer} <- answers(unquote(module), runs: 0) do
          assert {name, answer.verdict} == {name, :unknown}
        end
      end
    end
  end

  test "the set is as large as it has to be" do
    names =
      for module <- [Claims.Money, Claims.Access, Claims.Data],
          [%{claim: {:law, {_, name, _}}}] <- Laws.goals(Program.new(own: [module]), [module]),
          do: Atom.to_string(name)

    {claims, twins} = Enum.split_with(names, &String.starts_with?(&1, "true_"))
    assert length(claims) >= 32
    assert length(twins) >= length(claims)
    assert length(claims) - map_size(@open) >= 32
  end

  defp answers(module, opts) do
    program = Program.new(own: [module])
    goals = Laws.goals(program, [module])
    {:ok, %{answers: answers}} = Laws.run(program, goals, opts)
    assert Enum.sort(Enum.map(answers, & &1.claim)) == Enum.sort(Enum.map(goals, &hd(&1).claim))
    for %{claim: {:law, {_, name, _}}} = answer <- answers, do: {Atom.to_string(name), answer}
  end
end
