defmodule Sequent.RenamedTest do
  @moduledoc """
  The same code with other names and in another order gets the same answers.

  A prover can depend on such things without anybody noticing. It may try the facts in the order in which they stand, or
  find a proof only because of the order of some names.
  """
  use ExUnit.Case, async: true

  alias Sequent.Against
  alias Sequent.Against.Changes
  alias Sequent.Laws
  alias Sequent.Program
  alias Sequent.Test.Claims
  alias Sequent.Test.Edits
  alias Sequent.Test.Inductions
  alias Sequent.Test.Renamed
  alias Sequent.Test.Versions

  @moduletag :engine
  @moduletag :soundness

  @modules [
    {Inductions, "test/support/inductions.ex"},
    {Claims.Money, "test/support/claims/money.ex"},
    {Claims.Access, "test/support/claims/access.ex"},
    {Claims.Data, "test/support/claims/data.ex"}
  ]

  # What the original says about each law is in `InductionTest` and `ClaimsTest`: every `true_` law is proved, and no `false_`
  # law ever is. A false law takes long, because everything is tried before the prover gives up.
  for {module, file} <- @modules do
    @tag timeout: 120_000
    test "true laws of #{inspect(module)} are proved with other names" do
      answers = answers(unquote(module), unquote(file), "true_")
      assert length(answers) >= 6
      assert [] == for({_, verdict} = answer when verdict != :proved <- answers, do: answer)
    end

    @tag :slow
    @tag timeout: 240_000
    test "false laws of #{inspect(module)} are not proved with other names" do
      answers = answers(unquote(module), unquote(file), "false_")
      assert length(answers) >= 6
      assert [] == for({_, :proved} = answer <- answers, do: answer)
    end
  end

  # No law is tried out first, so that all of it depends on the reasoning.
  defp answers(module, file, start) do
    # credo:disable-for-next-line Credo.Check.Warning.UnsafeToAtom
    other = Module.concat(Renamed, module)
    source = File.read!(file)
    program = Program.new(own: [other], new: load!(Renamed.source(source, other)))

    goals =
      for [%{claim: {_, {_, name, _}}} | _] = goals <- Laws.goals(program, [other]),
          String.starts_with?(Renamed.old_name(name), start),
          do: goals

    {:ok, %{answers: answers}} = Laws.run(program, goals, jobs: 4, runs: 0)

    for %{claim: {_, {_, name, _}}} = answer <- answers,
        do: {Renamed.old_name(name), answer.verdict}
  end

  test "the names are other names, and they stand in another order" do
    source = """
    defmodule Before do
      @type small :: 0..9
      @spec one(small()) :: small()
      def one(x) when x > 0, do: two(x)
      def one(_), do: 0
      defp two(x), do: for(<<y::size(x) <- <<x>> >>, do: y) |> Enum.map(&one/1) |> length()
    end
    """

    [small, one, two, x, y] = for name <- [:small, :one, :two, :x, :y], do: Renamed.name(name)

    expected = """
    defmodule Now do
      @type #{small} :: 0..9
      defp #{two}(#{x}), do: for(<<#{y}::size(#{x}) <- <<#{x}>> >>, do: #{y}) |> Enum.map(&#{one}/1) |> length()
      @spec #{one}(#{small}()) :: #{small}()
      def #{one}(#{x}) when #{x} > 0, do: #{two}(#{x})
      def #{one}(_), do: 0
    end
    """

    assert parsed(Renamed.source(source, Now)) == parsed(expected)
  end

  defp parsed(source),
    do:
      source |> Code.string_to_quoted!() |> Macro.prewalk(&Macro.update_meta(&1, fn _ -> [] end))

  # Facts about functions are found by running them, so the module has to be there, like the one that it was made from.
  defp load!(source) do
    Code.put_compiler_option(:debug_info, true)

    {modules, _} =
      ExUnit.CaptureIO.with_io(:stderr, fn -> Code.compile_string(source, "lib/renamed.ex") end)

    for {_, binary} <- modules, do: binary
  end

  test "edits have the same answers with other names" do
    edits =
      for {list, edits} <- [
            harmless: Edits.harmless(),
            beyond: Edits.beyond(),
            harmful: Edits.harmful()
          ],
          {name, old, new} <- edits,
          do: {"#{list}_#{name}", old, new}

    before = compared(edits, "Before", &inside/2)

    now =
      edits
      |> Enum.reverse()
      |> compared("Now", fn source, module ->
        source |> inside(module) |> Renamed.source(module)
      end)

    assert map_size(before) == length(edits)
    assert now == before

    # SQ12-R6: equality alone lets the same mistake pass twice.
    harmful = for {"harmful_" <> _ = name, answers} <- before, do: {name, answers}
    assert length(harmful) == 41

    for {name, answers} <- harmful do
      assert {"run", verdict} = List.keyfind(answers, "run", 0), name
      assert verdict in [:unknown, :proved_if], name
    end
  end

  defp inside(source, module), do: "defmodule #{inspect(module)} do\n#{source}\nend"

  # Each edit is a program of its own.
  defp compared(edits, start, written) do
    edits
    |> Task.async_stream(
      fn {name, old, new} ->
        # credo:disable-for-next-line Credo.Check.Warning.UnsafeToAtom
        module = Module.concat([start <> Macro.camelize(name)])
        [old, new] = for source <- [old, new], do: Versions.compile(written.(source, module))
        program = Program.new(new: new, old: old, unread: [Outside])
        {:ok, answers} = Against.run(program, Changes.list(program).edited, jobs: 1)

        {name,
         Enum.sort(
           for %{claim: {:same, {_, f, _}}} = answer <- answers,
               do: {Renamed.old_name(f), answer.verdict}
         )}
      end,
      timeout: 120_000,
      max_concurrency: 4
    )
    |> Map.new(fn {:ok, found} -> found end)
  end
end
