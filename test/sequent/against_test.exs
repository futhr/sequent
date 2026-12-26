defmodule Sequent.AgainstTest do
  use ExUnit.Case, async: true

  alias Sequent.Against
  alias Sequent.Against.Changes
  alias Sequent.Message
  alias Sequent.Peer
  alias Sequent.Program
  alias Sequent.Report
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
        Peer.start([], [changed: Changes.modules(program)] ++ Map.to_list(versions))

      {:ok, answers} =
        Against.run(program, Changes.list(program).edited, jobs: 4, peer: peer)

      Peer.stop(peer)
      told!(program, Changes.list(program), answers)
      {name, Map.new(answers, &{&1.claim, &1})}
    end)
  end

  # Whatever the answers are, they can be told, in words and as JSON.
  defp told!(program, changes, answers) do
    text = program |> Report.against(changes, answers) |> IO.iodata_to_binary()
    assert text =~ "#{length(changes.edited)} functions edited"

    for %{claim: {:same, function}, verdict: verdict} when verdict != :proved <- answers,
        do: assert(text =~ Message.function(function))

    refute text =~ ~r/#Function|#PID/

    for answer <- answers do
      fields = program |> Report.json(answer) |> IO.iodata_to_binary() |> JSON.decode!()

      assert %{"claim" => "same", "function" => _, "verdict" => _, "assumptions" => _} =
               fields
    end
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
    changes = Changes.list(program)
    assert names.(changes.edited) == [:__struct__, :builds, :deep, :edited]
    assert names.(changes.added) == [:fresh]
    assert names.(changes.removed) == [:gone]
    assert names.(changes.specs) == [:kept]

    assert Changes.list(Versions.program(old, String.replace(old, "\n", "\n\n"))) == %{
             edited: [],
             added: [],
             removed: [],
             specs: [],
             unreadable: []
           }
  end

  defp verdicts(old, new, unread \\ []) do
    program = Versions.program(old, new, unread: unread)
    {:ok, answers} = Against.run(program, Changes.list(program).edited, jobs: 2)

    for answer <- answers,
        do: {elem(elem(answer.claim, 1), 1), answer.verdict, answer.assumptions}
  end

  test "an answer leans on edited functions, also when others lie in between" do
    old = """
    defmodule Between do
      def top(x), do: {middle(x), 1 + 1}
      def middle(x), do: [bottom(x)]
      def bottom(x), do: if(is_nil(x), do: 0, else: x)
    end
    """

    top = String.replace(old, "1 + 1", "2")

    good =
      String.replace(
        top,
        "if(is_nil(x), do: 0, else: x)",
        "(case x do nil -> 0; other -> other end)"
      )

    bad = String.replace(top, "if(is_nil(x), do: 0, else: x)", "x || 0")

    assert verdicts(old, good) == [{:bottom, :proved, []}, {:top, :proved, []}]

    assert [{:bottom, :unknown, _}, {:top, :proved_if, [same: {Between, :bottom, 1}]}] =
             verdicts(old, bad)
  end

  # The same module, compiled from Erlang, returning `result`.
  defp erlang(result) do
    forms = [
      {:attribute, 1, :module, :outside_erlang},
      {:attribute, 1, :export, [value: 0]},
      {:function, 1, :value, 0, [{:clause, 1, [], [], [{:integer, 1, result}]}]}
    ]

    {:ok, _, binary} = :compile.forms(forms, [:debug_info])
    binary
  end

  test "a call into changed code that cannot be read is not the same" do
    old = "defmodule Calls do def run(x), do: {:outside_erlang.value(), x, 1 + 1} end"
    new = String.replace(old, "1 + 1", "2")

    run = fn first, second ->
      program =
        Program.new(
          old: [erlang(first) | Versions.compile(old)],
          new: [erlang(second) | Versions.compile(new)]
        )

      changes = Changes.list(program)
      {:ok, [answer]} = Against.run(program, changes.edited)
      {changes.unreadable, answer.verdict}
    end

    assert run.(1, 1) == {[], :proved}
    assert run.(1, 2) == {[:outside_erlang], :unknown}
  end

  test "a call from outside notices that a function is no longer public" do
    old = """
    defmodule Inner do
      def twice(x), do: {x, x}
      def shown(x), do: twice(x)
    end

    defmodule Outer do
      def call(x), do: Inner.twice(x)
      def hand_on(list), do: Enum.map(list, &Inner.twice/1)
      def ask(x), do: Inner.shown(x)
    end
    """

    new = String.replace(old, "def twice", "defp twice")

    assert [{:call, :unknown, _}, {:hand_on, verdict, _}] = Enum.sort(verdicts(old, new))
    assert verdict in [:unknown, :proved_if]
    assert verdicts(new, new) == []
  end

  test "functions that a macro wrote are compared like all others" do
    old = "defmodule Written do def __schema__(:fields), do: [:a] end"
    new = "defmodule Written do def __schema__(:fields), do: [:a, :b] end"
    assert [{:__schema__, :unknown, _}] = verdicts(old, new)
  end

  test "an unedited helper is read when the edit relies on what it does" do
    old = """
    defmodule Scaled do
      def run(x, n) when is_integer(x) and is_integer(n), do: keep(scale(x, n))
      def scale(x, 0), do: x
      def scale(x, n), do: scale(x * 10, n - 1)
      def keep(x), do: {:ok, to_string(x)}
    end
    """

    body = "keep(scale(x, n))"
    good = String.replace(old, body, "if(n == 0, do: keep(x), else: #{body})")
    bad = String.replace(old, body, "if(n == 1, do: keep(x), else: #{body})")
    assert verdicts(old, good) == [{:run, :proved, []}]
    assert [{:run, :unknown, []}] = verdicts(old, bad)
  end

  describe "a private function is judged by its callers" do
    defp judged(old, new) do
      program = Versions.program(old, new)
      {:ok, answers} = Against.run(program, Changes.list(program).edited, jobs: 2)
      Map.new(answers, &{elem(elem(&1.claim, 1), 1), {&1.verdict, &1.detail[:inputs]}})
    end

    test "when no caller gives it an input that is treated differently" do
      old = """
      defmodule Narrow do
        def run(x) when is_integer(x), do: size(x)
        def run(_), do: :error
        defp size(x) when is_integer(x), do: x * 2
        defp size(_), do: 0
      end
      """

      new = String.replace(old, "  defp size(_), do: 0\n", "")
      assert judged(old, new) == %{size: {:proved, :callers}}

      # Now the clause that is gone can be reached.
      open = &String.replace(&1, "def run(_), do: :error", "def run(x), do: size(x)")
      assert %{size: {:unknown, _}} = judged(open.(old), open.(new))
    end

    test "through other private functions" do
      old = """
      defmodule Chain do
        def run(x), do: x |> wrap() |> hd()
        defp wrap(x), do: [x, made(x)]
        defp made(x), do: {x}
      end
      """

      new = String.replace(old, "do: {x}", "do: {x, x}")
      assert judged(old, new) == %{made: {:proved, :callers}}
      assert %{made: {:unknown, _}} = judged(old, new |> String.replace("|> hd()", "|> tl()"))
    end

    test "but not when one of two callers shows the difference" do
      old = """
      defmodule Two do
        def one(x), do: hd(made(x))
        def two(x), do: made(x)
        defp made(x), do: [x, 1]
      end
      """

      assert %{made: {:unknown, _}} = judged(old, String.replace(old, "[x, 1]", "[x, 2]"))
    end

    test "but not when it leaves the module as a value" do
      old = """
      defmodule Handed do
        def run(x) when is_integer(x), do: {made(x), &made/1}
        defp made(x) when is_integer(x), do: x
        defp made(_), do: 0
      end
      """

      assert %{made: {:unknown, _}} = judged(old, String.replace(old, "do: 0", "do: 1"))
    end
  end
end
