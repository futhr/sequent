defmodule Sequent.StoreTest do
  use ExUnit.Case, async: true

  alias Sequent.Check
  alias Sequent.Engine
  alias Sequent.Engine.Session
  alias Sequent.Program
  alias Sequent.Store
  alias Sequent.Test.FakeEngine

  @moduletag :tmp_dir

  defp question(claim) do
    "(set-logic ALL)\n(declare-const x Int)\n(assert (not #{claim}))\n(check-sat)\n"
  end

  test "keeps answers from one run to the next", %{tmp_dir: folder} do
    path = Path.join(folder, "below/answers")
    store = Store.open(path)
    key = Store.key("a question")

    assert Store.fetch(store, key) == :error
    assert Store.put(store, key, :closed) == :ok
    assert Store.put_term(store, Store.key("a term"), {:some, "term"}) == :ok
    assert Store.save(store) == :ok
    assert File.ls!(Path.dirname(path)) == ["answers"]

    again = Store.open(path)
    assert Store.fetch(again, key) == {:ok, :closed}
    assert Store.fetch_term(again, Store.key("a term")) == {:ok, {:some, "term"}}
    assert Store.fetch(again, Store.key("a question ")) == :error
  end

  test "two runs at the same time lose nothing", %{tmp_dir: folder} do
    path = Path.join(folder, "answers")
    [one, two] = [Store.open(path), Store.open(path)]
    Store.put(one, Store.key("one"), :open)
    Store.put(two, Store.key("two"), :closed)
    Store.save(one)
    Store.save(two)

    store = Store.open(path)
    assert Store.fetch(store, Store.key("one")) == {:ok, :open}
    assert Store.fetch(store, Store.key("two")) == {:ok, :closed}
  end

  test "a file that is damaged or belongs to something else counts as none", %{tmp_dir: folder} do
    path = Path.join(folder, "answers")
    key = Store.key("a question")
    store = Store.open(path)
    Store.put(store, key, :closed)
    Store.save(store)
    whole = File.read!(path)

    {format, belongs_to, round, answers} = :erlang.binary_to_term(whole)
    other = :erlang.term_to_binary({format, Store.key(belongs_to), round, answers})
    newer = :erlang.term_to_binary({format + 1, belongs_to, round, answers})

    for text <- ["", "nonsense", binary_part(whole, 0, div(byte_size(whole), 2)), other, newer] do
      File.write!(path, text)
      assert Store.fetch(Store.open(path), key) == :error
    end

    File.write!(path, whole)
    assert Store.fetch(Store.open(path), key) == {:ok, :closed}
  end

  test "answers that nobody asked for in many runs are dropped", %{tmp_dir: folder} do
    path = Path.join(folder, "answers")
    {used, unused} = {Store.key("used"), Store.key("unused")}
    store = Store.open(path)
    for key <- [used, unused], do: Store.put(store, key, :open)
    Store.save(store)

    for _ <- 1..60 do
      store = Store.open(path)
      assert Store.fetch(store, used) == {:ok, :open}
      Store.save(store)
    end

    store = Store.open(path)
    assert Store.fetch(store, used) == {:ok, :open}
    assert Store.fetch(store, unused) == :error
  end

  test "a question that was asked before needs no engine", %{tmp_dir: folder} do
    store = Store.open(Path.join(folder, "answers"))
    {true_one, false_one} = {question("(>= (* x x) x)"), question("(> x 0)")}
    {:ok, session} = Session.new(store: store)

    assert {:proved, session} = Engine.prove(session, true_one)
    assert {:open, session} = Engine.prove(session, false_one)
    Session.stop(session)

    # This program does not exist, so a question to it would fail.
    {:ok, session} = Session.new(store: store, path: "/nowhere/cvc5")
    assert {:proved, session} = Engine.prove(session, true_one)
    assert {:open, session} = Engine.prove(session, false_one)
    # It counts like one that was asked.
    assert session.asked == 2
  end

  @basket """
  defmodule Moved.Basket do
    use Sequent

    @ensures result >= first(prices)
    @spec total([non_neg_integer()]) :: non_neg_integer()
    def total(prices)
    def total([]), do: 0
    def total([price | rest]), do: price + total(rest)

    @spec first([non_neg_integer()]) :: non_neg_integer()
    def first([]), do: 0
    def first([price | _]), do: price

    law twice(n :: integer()), do: n + n == 2 * n
  end
  """

  test "moved lines, comments and other names for variables ask nothing new", %{tmp_dir: folder} do
    Code.put_compiler_option(:debug_info, true)
    store = Store.open(Path.join(folder, "answers"))

    edited =
      @basket
      |> String.replace("  law twice", "\n  # Said once more.\n\n  law twice")
      |> String.replace("price |", "cents |")
      |> String.replace("do: price", "do: cents")

    [{first, kept}, {second, kept_then}] =
      for source <- [@basket, edited] do
        [{module, beam}] = Code.compile_string(source, "lib/basket.ex")
        :code.delete(module)
        :code.purge(module)
        program = Program.new(new: [beam], own: [module])
        {:ok, answers} = Check.run(program, [module], store: store, jobs: 1)
        {Enum.map(answers, &{&1.claim, &1.verdict, &1.line}), :ets.info(store.table, :size)}
      end

    assert first |> Enum.map(&elem(&1, 1)) |> Enum.uniq() == [:proved]
    assert Enum.map(first, &Tuple.delete_at(&1, 2)) == Enum.map(second, &Tuple.delete_at(&1, 2))
    assert first != second
    assert kept > 0 and kept == kept_then
  end

  test "another text or another limit is another question", %{tmp_dir: folder} do
    store = Store.open(Path.join(folder, "answers"))
    {:ok, session} = Session.new(store: store, path: FakeEngine.answering("sat"))
    text = question("(> x 0)")
    {:open, session} = Engine.prove(session, text)
    Session.stop(session)

    {:ok, session} = Session.new(store: store, path: FakeEngine.script("exit 3"))
    assert {:open, session} = Engine.prove(session, text)
    assert {{:failed, _}, session} = Engine.prove(session, text <> " ")
    assert {{:failed, _}, session} = Engine.prove(session, text, steps: 7)

    # A failure says nothing, so it is not kept.
    assert {{:failed, _}, _} = Engine.prove(session, text <> " ")
  end

  test "a limit that was reached is kept, and counts as before", %{tmp_dir: folder} do
    store = Store.open(Path.join(folder, "answers"))
    Store.put(store, Store.key(["question 200000\n", "hard"]), :budget)
    {:ok, session} = Session.new(store: store, path: "/nowhere/cvc5")
    assert {:budget, %{exhausted: 1, asked: 1}} = Engine.prove(session, "hard", retry: false)
  end
end
