defmodule Sequent.Against.EditsTest do
  use ExUnit.Case, async: true

  alias Sequent.Against
  alias Sequent.Against.Changes
  alias Sequent.Against.Edits
  alias Sequent.Identity
  alias Sequent.Test.Pieces
  alias Sequent.Test.Versions

  @moduletag :soundness

  setup_all do
    answers =
      for {kind, edits} <- [same: Pieces.same(), different: Pieces.different()], into: %{} do
        %{old: old, new: new} = Pieces.sources(edits, Pieced)
        program = Versions.program(old, new)
        {:ok, answers} = Against.run(program, Changes.list(program).edited, jobs: 4)

        {kind,
         for(
           %{claim: {:same, {module, :f, _}}} = answer <- answers,
           into: %{},
           do: {module, answer}
         )}
      end

    answers
  end

  defp module({name, _, _, _}), do: Module.safe_concat(Pieced, Macro.camelize("#{name}"))

  test "a harmless edit in one place is found, whatever stands around it", %{same: answers} do
    for edit <- Pieces.same() do
      assert %{verdict: :proved, assumptions: []} = answers[module(edit)], "#{elem(edit, 0)}"
    end
  end

  test "a harmful one is never called the same", %{different: answers} do
    for edit <- Pieces.different() do
      answer = answers[module(edit)]
      # With a condition that does not hold, nothing is claimed.
      refute match?(%{verdict: :proved}, answer), "#{elem(edit, 0)}"
      if answer.verdict == :proved_if, do: assert(answer.assumptions != [], "#{elem(edit, 0)}")
    end
  end

  describe "the places that are asked about" do
    defp asked(old, new, proof \\ nil) do
      program =
        Versions.program("defmodule Asked do\n#{old}\nend", "defmodule Asked do\n#{new}\nend")

      Identity.index(program)

      {found, asked} =
        Edits.same(program, {Asked, :f, 1}, [], fn piece, asked ->
          {proof, [{Macro.to_string(piece.old), Macro.to_string(piece.new)} | asked]}
        end)

      {found, Enum.reverse(asked)}
    end

    test "are the smallest ones that differ" do
      old = "def f(x), do: {IO.puts(x), [x + 1], x * 2}"
      new = "def f(x), do: {IO.puts(x), [x + 2], x * 2}"

      assert {%{proofs: [:yes], assumed: []}, [{"1", "2"}]} =
               asked(old, String.replace(new, "[x + 2]", "[x + 2]"), :yes)
    end

    test "grow when a small one has no proof, and stop at effects" do
      old = "def f(x), do: {IO.puts(x), [x + 1]}"
      new = "def f(x), do: {IO.puts(x), [x + 2]}"
      assert {nil, asked} = asked(old, new)
      assert [{"1", "2"}, {":erlang.+(x, 1)", ":erlang.+(x, 2)"} | larger] = asked
      assert larger == [{"[:erlang.+(x, 1)]", "[:erlang.+(x, 2)]"}]
    end

    test "leave out what both have in common" do
      old = "def f(x), do: x |> Enum.sort() |> Enum.reverse() |> hd()"
      new = "def f(x), do: x |> Enum.sort() |> Enum.reverse([]) |> hd()"
      assert {%{proofs: [:yes]}, [{old, new}]} = asked(old, new, :yes)
      refute old =~ "sort" or new =~ "sort"
    end
  end
end
