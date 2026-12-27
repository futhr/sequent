defmodule Sequent.CacheTest do
  use ExUnit.Case, async: true

  alias Sequent.Cache
  alias Sequent.Check
  alias Sequent.Index
  alias Sequent.Program
  alias Sequent.Store

  @moduletag :tmp_dir

  # Each one can use those before it.
  @project [
    names: "defprotocol Stall.Named do\n  def name(value)\nend",
    price: """
    defmodule Stall.Price do
      use Sequent
      defstruct cents: 0
      @type t :: %__MODULE__{cents: non_neg_integer()}

      @ensures result.cents == a.cents + b.cents
      @spec add(t(), t()) :: t()
      def add(a, b), do: %__MODULE__{cents: a.cents + b.cents}
    end
    """,
    numbers: "defimpl Stall.Named, for: Integer do\n  def name(_), do: \"number\"\nend",
    named: "defimpl Stall.Named, for: Stall.Price do\n  def name(_), do: \"price\"\nend",
    limits:
      "defmodule Stall.Limits do\n  @type small :: 0..9\n  @spec most() :: 100\n  def most, do: 100\nend",
    basket: """
    defmodule Stall.Basket do
      use Sequent
      alias Stall.Price

      @ensures result.cents == Enum.sum(for price <- prices, do: price.cents)
      @spec total([Price.t()]) :: Price.t()
      def total(prices)
      def total([]), do: %Price{}
      def total([price | rest]), do: Price.add(price, total(rest))
    end
    """,
    handlers: """
    defmodule Stall.Handlers do
      use Sequent
      @all [first: {Stall.Limits, :most}]
      @spec all() :: keyword({module(), atom()})
      def all, do: @all
    end
    """,
    typed: """
    defmodule Stall.Typed do
      use Sequent
      @spec digit(Stall.Limits.small()) :: 0..9
      def digit(x), do: x
    end
    """,
    shown: """
    defmodule Stall.Shown do
      use Sequent
      law named(value :: Stall.Named.t()), do: is_binary(Stall.Named.name(value))
    end
    """,
    fee: """
    defmodule Stall.Fee do
      @spec rate(integer()) :: integer()
      def rate(x), do: x * 3
    end
    """,
    cost: """
    defmodule Stall.Cost do
      @spec of(integer()) :: integer()
      def of(x), do: x + Stall.Fee.rate(x)
    end
    """,
    bill: """
    defmodule Stall.Bill do
      use Sequent
      law through_another(x :: non_neg_integer()), do: Stall.Cost.of(x) >= x
    end
    """,
    fees: """
    defmodule Stall.Fees do
      use Sequent
      @spec all([integer()]) :: [integer()]
      def all(xs), do: Enum.map(xs, &Stall.Fee.rate/1)
    end
    """,
    alone: """
    defmodule Stall.Alone do
      use Sequent
      law twice(x :: integer()), do: x + x == 2 * x
    end
    """
  ]

  defp build(project) do
    Code.put_compiler_option(:debug_info, true)

    compiled =
      for {name, source} <- project,
          {module, binary} <- Code.compile_string(source, "lib/#{name}.ex"),
          do: {module, binary}

    for {module, _} <- compiled do
      :code.purge(module)
      :code.delete(module)
    end

    for {_, binary} <- compiled, do: binary
  end

  defp edit(name, from, to) do
    source = @project[name]
    assert source =~ from
    Keyword.replace!(@project, name, String.replace(source, from, to))
  end

  # The answers, and the modules that were looked at.
  defp check(beams, store, question \\ :check) do
    index = Index.new(beams, [], store)
    program = Program.new(files: index.beams, own: Map.keys(index.modules))
    written = for {module, %{written: true}} <- index.modules, do: module
    test = self()

    ask = fn missing ->
      send(test, {:asked, missing})
      around = index |> Index.reach(missing) |> Enum.filter(&index.modules[&1].written)
      {:ok, answers} = Check.run(program, missing, runs: 50, around: around -- missing)

      {:ok,
       Map.new(missing, fn m ->
         {m, for(%{claim: {_, {^m, _, _}}} = a <- answers, do: %{a | time: 0})}
       end)}
    end

    {:ok, found} = Cache.run(index, store, {question, written}, fn _ -> :ok end, ask)

    asked =
      receive do
        {:asked, modules} -> Enum.sort(modules)
      after
        0 -> []
      end

    {found, asked}
  end

  @edits [
    {:nothing, nil, []},
    {"code that others call", {:price, "a.cents + b.cents}", "a.cents + b.cents + 1}"},
     [Stall.Basket, Stall.Price, Stall.Shown]},
    {"what a function ensures", {:price, "result.cents == a", "result.cents >= a"},
     [Stall.Basket, Stall.Price, Stall.Shown]},
    {"a default of a struct", {:price, "defstruct cents: 0", "defstruct cents: 1"},
     [Stall.Basket, Stall.Price, Stall.Shown]},
    {"what a function calls that is called, and what is only named with &",
     {:fee, "x * 3", "x * 2 + x"}, [Stall.Bill, Stall.Fees]},
    {"a law", {:alone, "2 * x", "3 * x"}, [Stall.Alone]},
    {"a type, and a module that only a constant names", {:limits, "0..9", "0..10"},
     [Stall.Handlers, Stall.Typed]},
    # Nobody can call these without naming the protocol.
    {"what a struct does in a protocol", {:named, "\"price\"", ":price"}, [Stall.Shown]},
    {"what a number does in a protocol", {:numbers, "\"number\"", "\"n\""}, [Stall.Shown]},
    {"for whom a protocol does something", {:numbers, "for: Integer", "for: Atom"}, [Stall.Shown]}
  ]

  test "after an edit, the answers are those of a fresh run", %{tmp_dir: folder} do
    store = Store.open(Path.join(folder, "answers"))
    before = build(@project)
    {first, asked} = check(before, store)

    all = [
      Stall.Alone,
      Stall.Basket,
      Stall.Bill,
      Stall.Fees,
      Stall.Handlers,
      Stall.Price,
      Stall.Shown,
      Stall.Typed
    ]

    assert asked == all

    assert for({_, answers} <- first, %{verdict: verdict} <- answers, uniq: true, do: verdict) ==
             [:proved]

    for {what, change, expected} <- @edits do
      now =
        if change,
          do: build(edit(elem(change, 0), elem(change, 1), elem(change, 2))),
          else: before

      {found, asked} = check(now, store)
      {fresh, _} = check(now, nil)
      assert {what, asked} == {what, expected}
      assert {what, found} == {what, fresh}
      # Going back needs nothing new.
      assert {^first, []} = check(before, store)
    end
  end

  test "a module that appears is noticed by those that name it", %{tmp_dir: folder} do
    store = Store.open(Path.join(folder, "answers"))
    without = @project |> Keyword.delete(:limits) |> build()
    check(without, store)
    {_, asked} = @project |> build() |> check(store)
    assert asked == [Stall.Handlers, Stall.Typed]
  end

  # This happened: the facts of an older Sequent about a module had other fields, and the newer one stopped.
  test "what an older Sequent found out about a module is not used", %{tmp_dir: folder} do
    store = Store.open(Path.join(folder, "answers"))
    beams = build(@project)

    for beam <- beams do
      key = Store.key(["module ", Store.key(beam)])
      Store.put_term(store, key, {:beam_lib.info(beam)[:module], %{digest: Store.key(beam)}})
    end

    assert Index.new(beams, [folder], store).modules == Index.new(beams, [folder], nil).modules
  end

  test "another question, another package and another Sequent need new answers", %{
    tmp_dir: folder
  } do
    beams = build(@project)
    index = Index.new(beams, [folder], nil)
    key = Index.key(index, Stall.Alone, {:check, 400})

    assert key ==
             Index.key(Index.new(Enum.reverse(beams), [folder], nil), Stall.Alone, {:check, 400})

    assert key != Index.key(index, Stall.Alone, {:check, 100})
    assert key != Index.key(index, Stall.Typed, {:check, 400})

    File.write!(Path.join(folder, "Elixir.Package.beam"), "something")
    assert key != Index.key(Index.new(beams, [folder], nil), Stall.Alone, {:check, 400})
  end

  test "an answer that was not finished is not kept", %{tmp_dir: folder} do
    store = Store.open(Path.join(folder, "answers"))
    index = @project |> build() |> Index.new([], store)
    answer = %Sequent.Answer{claim: {:law, {Stall.Alone, :twice, 1}}, verdict: :aborted}
    ask = fn [Stall.Alone] -> {:ok, %{Stall.Alone => [answer]}} end

    for _ <- 1..2 do
      assert {:ok, %{Stall.Alone => [^answer]}} =
               Cache.run(index, store, {:check, [Stall.Alone]}, &send(self(), {:known, &1}), ask)

      assert_received {:known, known} when known == %{}
    end

    assert Cache.run(index, store, {:check, [Stall.Alone]}, & &1, fn _ -> {:error, :why} end) ==
             {:error, :why}
  end
end
