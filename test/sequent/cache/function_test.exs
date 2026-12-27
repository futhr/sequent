defmodule Sequent.Cache.FunctionTest do
  use ExUnit.Case, async: true

  alias Sequent.Cache
  alias Sequent.Index
  alias Sequent.Peer
  alias Sequent.Program
  alias Sequent.Store
  alias Sequent.Sweep

  @moduletag :tmp_dir

  @project [
    price: """
    defmodule Depot.Price do
      defstruct cents: 0
      @type t :: %__MODULE__{cents: non_neg_integer()}
      @type small :: 0..9

      @spec add(t(), t()) :: t()
      def add(a, b), do: %{a | cents: a.cents + b.cents}

      @spec digit(small()) :: 0..9
      def digit(x), do: x

      @spec most() :: 1..100
      def most, do: 100

      @spec count([t()]) :: non_neg_integer()
      def count([]), do: 0
      def count([_ | rest]), do: 1 + count(rest)
    end
    """,
    shown:
      "defimpl String.Chars, for: Depot.Price do\n  def to_string(price), do: Integer.to_string(price.cents)\nend",
    fault: """
    defmodule Depot.Fault do
      defexception [:code]
      def message(fault), do: "fault " <> Integer.to_string(fault.code)
    end
    """,
    late: """
    defmodule Depot.Late do
      defexception [:module]
      def message(late), do: late.module.text()
    end
    """,
    text: "defmodule Depot.Text do\n  def text, do: :late\nend",
    order: """
    defmodule Depot.Order do
      def compare(a, b), do: if(a < b, do: :lt, else: :gt)
      def order, do: __MODULE__
    end
    """,
    basket: """
    defmodule Depot.Basket do
      alias Depot.Price

      @spec double(Price.t()) :: Price.t()
      def double(price), do: Price.add(price, price)

      @spec label(Price.t()) :: String.t()
      def label(price), do: String.Chars.to_string(price)

      @spec check(integer()) :: :ok
      def check(code) do
        if code > 5, do: raise(Depot.Fault, code: 7)
        :ok
      end

      @spec now(integer()) :: integer()
      def now(x) do
        a = System.os_time()
        b = System.unique_integer()
        a + b + x
      end

      @spec limit() :: integer()
      def limit, do: Price.most()

      @spec late(integer()) :: :ok
      def late(x) do
        if x > 5, do: raise(Depot.Late, module: Depot.Text)
        :ok
      end

      @spec joined([Price.t()]) :: String.t()
      def joined(prices), do: Enum.join(prices, ",")

      @spec sorted([integer()]) :: [integer()]
      def sorted(list) do
        order = Depot.Order.order()
        Enum.sort(list, order)
      end

      @spec pairs([Price.t()]) :: non_neg_integer()
      def pairs(prices), do: 2 * Price.count(prices)
    end
    """
  ]

  # The protocol is put together in this VM already, so an implementation of it has no effect here. The functions run in another VM.
  defp build(project) do
    Code.put_compiler_option(:debug_info, true)

    {compiled, _} =
      Code.with_diagnostics(fn ->
        for {name, source} <- project,
            {module, binary} <- Code.compile_string(source, "lib/#{name}.ex"),
            do: {module, binary}
      end)

    for {module, _} <- compiled do
      :code.purge(module)
      :code.delete(module)
    end

    for {_, binary} <- compiled, do: binary
  end

  defp edit({name, source}), do: [{name, source} | @project]

  defp edit({name, from, to}) do
    source = @project[name]
    assert source =~ from
    Keyword.replace!(@project, name, String.replace(source, from, to))
  end

  # The answers, and the functions that were looked at.
  defp sweep(beams, peer, store) do
    named = for beam <- beams, do: {:beam_lib.info(beam)[:module], beam}
    assert length(Peer.add(peer, named)) == length(beams)
    program = Program.new(index: Index.new(beams, [], store))
    functions = Sweep.functions(program, [Depot.Price, Depot.Basket])
    test = self()
    opts = [store: store, peer: peer, runs: 50, jobs: 2]

    work = %{
      before: fn _ -> :ok end,
      known: fn _ -> :ok end,
      ask: fn {_, _, name, _} = function, session ->
        send(test, {:asked, name})
        Sweep.check(program, function, session, opts)
      end
    }

    {:ok, answers} = Cache.each(program, {:sweep, functions}, opts, work)
    {answers, asked([])}
  end

  defp asked(names) do
    receive do
      {:asked, name} -> asked([name | names])
    after
      0 -> Enum.sort(names)
    end
  end

  @edits [
    {"nothing", nil, []},
    {"lines above everything",
     {:basket, "  alias Depot.Price\n", "  # one\n\n  # two\n  alias Depot.Price\n"}, []},
    {"a new function above the others",
     {:basket, "  alias Depot.Price\n",
      "  alias Depot.Price\n  def new(x), do: if(x, do: 1, else: 2)\n"}, []},
    {"an empty line in the middle of a function",
     {:basket, "    a = System.os_time()\n", "    a = System.os_time()\n\n"}, []},
    {"two lines that become one", {:basket, "os_time()\n    b", "os_time(); b"}, [:now]},
    {"a function that another one calls", {:price, "a.cents + b.cents", "b.cents + a.cents + 0"},
     [:add, :double]},
    {"a `@spec` that nobody needs", {:price, "most() :: 1..100", "most() :: 1..101"}, [:most]},
    {"a `@spec` that another function needs",
     {:price, "count([t()]) :: non_neg_integer()", "count([t()]) :: integer()"},
     [:count, :pairs]},
    {"a type", {:price, "small :: 0..9", "small :: 0..10"}, [:digit]},
    # Any function that mentions the module could run the implementation for its struct.
    {"what a protocol does", {:shown, "Integer.to_string(price.cents)", "\"none\""},
     [:add, :count, :double, :joined, :label, :limit, :pairs]},
    {"an order that only a value tells about", {:order, "a < b", "a > b"}, [:sorted]},
    {"the text of an exception", {:fault, "\"fault \"", "\"error \""}, [:check]},
    {"a module with a function that a call could mean",
     {:other, "defmodule Depot.Other do\n  def text, do: :other\nend"}, [:late]},
    {"a module with another function",
     {:other, "defmodule Depot.Other do\n  def worth(x), do: x\nend"}, []},
    {"what the text of an exception is made from", {:text, ":late", ":later"}, [:late]},
    {"a number", {:basket, "code: 7", "code: 8"}, [:check]}
  ]

  # A call that failed before is tried once more, in addition to the others.
  test "after an edit, only what it touches is looked at, and the answers are those of a fresh run",
       %{tmp_dir: folder} do
    before = build(@project)
    {:ok, peer} = Peer.start([])
    first = folder |> Path.join("answers") |> Store.open()
    {_, asked} = sweep(before, peer, first)
    assert length(asked) == 13
    :ok = Store.save(first)

    for {{what, change, expected}, at} <- Enum.with_index(@edits) do
      path = Path.join(folder, "answers #{at}")
      File.cp!(first.path, path)
      now = if change, do: build(edit(change)), else: before
      {found, asked} = sweep(now, peer, Store.open(path))
      assert {what, asked} == {what, expected}
      {fresh, _} = sweep(now, peer, nil)
      assert {what, found} == {what, fresh}
    end

    Peer.stop(peer)
  end
end
