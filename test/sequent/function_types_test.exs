defmodule Sequent.FunctionTypesTest do
  use ExUnit.Case, async: true

  alias Sequent.Check
  alias Sequent.Program
  alias Sequent.Test.Functions

  @moduletag :engine

  # A run counts the arguments of a function that comes back, and does not call it. So the proof has to be right alone.
  test "a function has a type only if it gives what the type promises" do
    answers = answers(runs: 0)

    assert for(
             {"wrong", claim, name, answer} <- answers,
             holds?(answer),
             claim != :never_raises,
             do: name
           ) == []

    assert for({"true", _, name, answer} <- answers, not holds?(answer), do: name) == []

    # The only thing taken for granted is that a function of which nobody has the code returns.
    taken =
      for {"true", _, _, answer} <- answers,
          assumption <- answer.assumptions,
          uniq: true,
          do: elem(assumption, 1)

    assert Enum.sort(taken) == [:function_value, {Functions, :my_map, 2}]
    assert Enum.count(answers, &match?({"true", :keeps_spec, _, _}, &1)) == 18
  end

  test "each wrong law is broken by a run" do
    laws = for {"wrong", :law, name, answer} <- answers(runs: 200), do: {name, answer.verdict}

    assert Enum.sort(laws) == [
             wrong_arity: :refuted,
             wrong_ints: :refuted,
             wrong_raises: :refuted
           ]
  end

  defp holds?(answer), do: answer.verdict in [:proved, :proved_if, :proved_if_returns]

  defp answers(opts) do
    {:ok, answers} = Check.run(Program.new(own: [Functions]), [Functions], [jobs: 4] ++ opts)

    for %{claim: {claim, {_, name, _}}} = answer <- answers, name not in [:my_map, :ints?] do
      [kind | _] = String.split("#{name}", "_", parts: 2)
      {kind, claim, name, answer}
    end
  end
end
