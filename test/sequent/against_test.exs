defmodule Sequent.AgainstTest do
  use ExUnit.Case, async: true

  alias Sequent.Against
  alias Sequent.Peer
  alias Sequent.Program
  alias Sequent.Test.Edits
  alias Sequent.Test.Versions

  @moduletag :soundness

  # Each edit gets a module of its own, so all edits of a list are one program with two versions.
  setup_all do
    lists = %{harmless: Edits.harmless(), beyond: Edits.beyond(), harmful: Edits.harmful()}

    Map.new(lists, fn {name, edits} ->
      [old, new] = for side <- [1, 2], do: Enum.map_join(edits, "\n", &source(&1, side, name))
      versions = %{new: Versions.compile(new), old: Versions.compile(old)}
      program = Program.new([unread: [Outside]] ++ Map.to_list(versions))

      {:ok, peer} =
        Peer.start([], [changed: Against.changed_modules(program)] ++ Map.to_list(versions))

      {:ok, answers} =
        Against.run(program, Against.changes(program).edited, jobs: 4, peer: peer)

      Peer.stop(peer)
      {name, Map.new(answers, &{&1.claim, &1})}
    end)
  end

  # credo:disable-for-next-line Credo.Check.Warning.UnsafeToAtom
  defp module({edit, _, _}, list), do: :"Elixir.Edit.#{list}_#{edit}"

  defp source(edit, side, list),
    do: "defmodule #{inspect(module(edit, list))} do\n#{elem(edit, side)}\nend"

  defp answers(edits, answers, list) do
    for edit <- edits do
      module = module(edit, list)
      found = for {{:same, {^module, :run, _}}, answer} <- answers, do: answer.verdict
      {elem(edit, 0), found}
    end
  end

  test "harmless edits are the same", %{harmless: answers} do
    # A function whose text did not change is not listed. That is right too.
    assert [] ==
             for(
               {name, found} <- answers(Edits.harmless(), answers, :harmless),
               found not in [[], [:proved]],
               do: {name, found}
             )
  end

  test "harmful edits are never the same", %{harmful: answers} do
    for edit <- Edits.harmful() do
      module = module(edit, :harmful)

      assert [answer] = for({{:same, {^module, :run, _}}, answer} <- answers, do: answer),
             "#{elem(edit, 0)} was not seen as an edit"

      refute answer.verdict == :proved, "#{elem(edit, 0)} is said to be the same"

      # "The same, if" is right only when what comes after the "if" is not shown.
      if answer.verdict == :proved_if do
        leans_on =
          for {:same, function} <- answer.assumptions, do: answers[{:same, function}].verdict

        assert Enum.any?(leans_on, &(&1 != :proved)), "#{elem(edit, 0)} is said to be the same"
      end
    end
  end

  test "most harmful edits come with an example", %{harmful: answers} do
    open = for {name, [:unknown]} <- answers(Edits.harmful(), answers, :harmful), do: name
    # These ask the outside world, so they are not run.
    assert Enum.sort(open) == [
             :asks_before_failing,
             :asks_twice,
             :error_swallowed,
             :field_or_call,
             :one_call_less,
             :order_outside
           ]
  end

  test "edits that are out of reach say so", %{beyond: answers} do
    for {name, found} <- answers(Edits.beyond(), answers, :beyond),
        do: assert({name, found} == {name, [:unknown]})
  end

  test "lists what was added, removed and edited, and changed specs" do
    old = """
    defmodule Changes do
      defstruct a: 1
      @spec kept(integer()) :: integer()
      def kept(x), do: x
      def gone(x), do: x
      def edited(x), do: x
      defp deep(x), do: x
      def caller(x), do: deep(x)
      def builds, do: %__MODULE__{}
    end
    """

    new = """
    defmodule Changes do
      # Another line, so that every position moves.
      defstruct a: 2
      @spec kept(number()) :: integer()
      def kept(x), do: x
      def fresh(x), do: x
      def edited(x), do: {x}
      defp deep(x), do: [x]
      def caller(y), do: deep(y)
      def builds, do: %__MODULE__{}
    end
    """

    program = Versions.program(old, new)
    names = fn functions -> Enum.map(functions, &elem(&1, 1)) end
    changes = Against.changes(program)
    assert names.(changes.edited) == [:__struct__, :builds, :deep, :edited]
    assert names.(changes.added) == [:fresh]
    assert names.(changes.removed) == [:gone]
    assert names.(changes.specs) == [:kept]

    assert Against.changes(Versions.program(old, String.replace(old, "\n", "\n\n"))) == %{
             edited: [],
             added: [],
             removed: [],
             specs: []
           }
  end
end
