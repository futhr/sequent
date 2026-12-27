defmodule Sequent.TroubleTest do
  @moduledoc """
  When an engine is stopped by the clock or fails, nothing is said about the code. This has to be so for every kind of claim, and
  none of it may be kept for the next run.
  """
  use ExUnit.Case, async: true

  alias Sequent.Against
  alias Sequent.Against.Changes
  alias Sequent.Answer
  alias Sequent.Cache
  alias Sequent.Check
  alias Sequent.Engine.Pinned
  alias Sequent.Engine.Session
  alias Sequent.Index
  alias Sequent.Program
  alias Sequent.Report
  alias Sequent.Store
  alias Sequent.Test.FakeEngine
  alias Sequent.Test.Versions

  # All of this holds, and the real engine proves it at once.
  @new """
  defmodule Meter do
    use Sequent

    @ensures result >= n
    @spec up(non_neg_integer()) :: non_neg_integer()
    def up(n) when n + n >= n, do: n + n

    law more(n :: non_neg_integer()), do: up(n + 1) > up(n)
  end
  """

  @old """
  defmodule Meter do
    def up(n), do: 2 * n
  end
  """

  # No engine finds a proof for this within its limits. It is true all the same.
  @hard """
  defmodule Cubes do
    use Sequent

    @ensures result == 0
    @spec sums(pos_integer(), pos_integer(), pos_integer()) :: integer()
    def sums(x, y, z) do
      if x * x * x + y * y * y == z * z * z, do: raise("found one"), else: 0
    end

    law none(x :: pos_integer(), y :: pos_integer(), z :: pos_integer()), do: x * x * x + y * y * y != z * z * z
  end
  """

  @unknown """
  while read -r line; do
    case "$line" in
      *check-sat*) echo unknown ;;
      *reason-unknown*) echo "(:reason-unknown resourceout)" ;;
      *get-value*) echo "((x N))" ;;
    esac
    case "$line" in
      *echo*) tag=${line#*\\"}; echo "\\"${tag%\\"*}\\"" ;;
    esac
  done
  """

  defp answers(engine, opts \\ [], source \\ @new) do
    program = Versions.single(source)
    opts = [path: engine, guard: 300, jobs: 4] ++ opts
    {:ok, answers} = Check.run(program, Program.modules(program, :new), opts)
    for answer <- answers, do: {elem(answer.claim, 0), program, answer}
  end

  defp compared(engine) do
    program = Versions.program(@old, @new)
    %{edited: edited} = Changes.list(program)
    {:ok, [answer]} = Against.run(program, edited, path: engine, guard: 300, jobs: 1)
    [{:same, program, answer}]
  end

  defp said(found) do
    for {claim, program, answer} <- found do
      text =
        if claim == :same,
          do:
            &Report.against(
              &1,
              %{edited: [], added: [], removed: [], specs: [], unreadable: []},
              [&2]
            ),
          else: &Report.claim/2

      {claim, answer.verdict, answer.kind, program |> text.(answer) |> IO.iodata_to_binary()}
    end
  end

  test "the real engine settles all of it" do
    {:ok, engine} = Pinned.locate(:cvc5)
    found = answers(engine, guard: 10_000)
    assert [:law, :ensures, :never_raises, :keeps_spec] -- Enum.map(found, &elem(&1, 0)) == []
    for {claim, _, answer} <- found, do: assert({claim, answer.verdict} == {claim, :proved})
  end

  for {name, kind, words} <- [
        {"never answers", :guard, "did not answer in time"},
        # Its exit status is known only if the question was written before the end of it.
        {"ends at once", :engine, "ended in the middle of a question"},
        {"talks nonsense", :engine, "an answer that Sequent does not understand. It said: moo"}
      ] do
    test "an engine that #{name} aborts every kind of claim" do
      engine =
        case unquote(name) do
          "never answers" -> FakeEngine.hanging()
          "ends at once" -> FakeEngine.script("exit 3")
          "talks nonsense" -> FakeEngine.answering("moo")
        end

      for {claim, verdict, kind, text} <- said(answers(engine) ++ compared(engine)) do
        assert {claim, verdict, kind} == {claim, :aborted, unquote(kind)}
        assert text =~ unquote(words)
      end
    end
  end

  test "a used up limit is told apart from a case that is open" do
    engine = FakeEngine.script(@unknown)

    for {claim, verdict, kind, text} when claim != :keeps_spec <-
          engine |> answers([], @hard) |> said() do
      assert {claim, verdict, kind} == {claim, :unknown, :budget}
      assert text =~ "within its limits"
    end

    open = FakeEngine.answering("sat")
    for {claim, _, kind, _} <- said(answers(open)), do: assert({claim, kind} == {claim, :open})
  end

  @tag :tmp_dir
  test "what the clock had a say in is not kept, unless it is a proof or a real failure", %{
    tmp_dir: folder
  } do
    beams = Versions.compile(@new)
    store = folder |> Path.join("answers") |> Store.open()
    program = Program.new(index: Index.new(beams, [], store))
    test = self()

    ask = fn {verdict, disturbed?}, session ->
      send(test, {:asked, verdict, disturbed?})
      session = if disturbed?, do: Session.disturb(session), else: session
      {[%Answer{claim: {:law, {Meter, :more, 1}}, verdict: verdict}], session}
    end

    work = %{before: & &1, known: & &1, ask: ask}
    verdicts = [:proved, :refuted, :unknown, :proved_if, :aborted]
    items = for verdict <- verdicts, disturbed? <- [false, true], do: {verdict, disturbed?}
    again = [aborted: false, aborted: true, proved_if: true, unknown: true]

    for expected <- [Enum.sort(items), again] do
      {:ok, _} = Cache.each(program, {:test, items}, [store: store, jobs: 2], work)
      assert asked([]) == expected
    end

    # The same for questions about everything at once. There, the store counts.
    for {verdict, disturbed?} = item <- items, round <- [1, 2] do
      Cache.all(store, {:all, item}, fn ->
        if disturbed?, do: Store.disturb(store)
        send(test, {:asked, verdict, disturbed?})
        {:ok, [%Answer{claim: {:law, {Meter, :more, 1}}, verdict: verdict}]}
      end)

      assert {item, round, asked([])} ==
               {item, round, if(round == 1 or item in again, do: [item], else: [])}
    end
  end

  defp asked(found) do
    receive do
      {:asked, verdict, disturbed?} -> asked([{verdict, disturbed?} | found])
    after
      0 -> Enum.sort(found)
    end
  end
end
