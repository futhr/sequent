defmodule Sequent.Peer do
  @moduledoc """
  A second VM in which code of the project runs.

  The VM that does the checking never runs that code, and never loads an earlier version of it. What the code prints is
  dropped, so it does not end up between the answers.

  With two versions of the same modules, all inputs run with one version. Then the changed modules are exchanged, and
  the inputs run again. One VM for both matters: the order of keys in a map can differ between two VMs, and would
  look like a difference between the versions.
  """

  alias Sequent.Peer.Keeper
  alias Sequent.Runner

  @enforce_keys [:keeper, :versions]
  defstruct [:keeper, :versions]

  @type side :: :new | :old
  @opaque t :: %__MODULE__{keeper: pid(), versions: map()}

  @typedoc "What happened to a call in the new and in the old version."
  @type pair :: {Runner.outcome(), Runner.outcome()}

  @loading 600_000

  @doc """
  Starts the second VM. `paths` are the folders with compiled code that it can use.

  Options for two versions:

    * `:new` and `:old` - the contents of the `.beam` files of each version. The folder of the project must not
      be among `paths` then, or a module that one version lacks would be found there;
    * `:changed` - the modules that have to be exchanged. All others are loaded once. The private functions of these
      modules can be called too: they are compiled once more, from their debug information, with everything exported.

  `:patience` is for `Sequent.Peer.Keeper`.
  """
  @spec start([Path.t()], keyword()) :: {:ok, t()} | {:error, term()}
  def start(paths, opts \\ []) do
    {new, old} = {by_module(opts[:new] || []), by_module(opts[:old] || [])}
    changed = Keyword.get(opts, :changed, [])
    exchanged = fn side -> Map.new(changed, &{&1, side[&1] && exported(side[&1])}) end
    unchanged = new |> Map.drop(changed) |> Map.to_list()

    with {:ok, keeper} <- Keeper.start(fn -> vm(paths, unchanged) end, opts) do
      {:ok, %__MODULE__{keeper: keeper, versions: %{new: exchanged.(new), old: exchanged.(old)}}}
    end
  end

  defp vm(paths, modules) do
    # Logs would go to standard output, which carries the answers.
    options = %{
      connection: :standard_io,
      args: [~c"-kernel", ~c"logger_level", ~c"none"],
      wait_boot: @loading
    }

    with {:ok, node, _} <- :peer.start(options) do
      # Elixir's own applications, such as Logger and Mix, lie next to each other.
      elixir =
        [folder(Kernel), "..", "..", "*", "ebin"]
        |> Path.join()
        |> Path.wildcard()
        |> Enum.map(&Path.expand/1)

      paths = Enum.uniq([folder(__MODULE__) | elixir ++ paths])
      :ok = :peer.call(node, :code, :add_paths, [Enum.map(paths, &to_charlist/1)], @loading)
      :ok = :peer.call(node, __MODULE__, :prepare, [], @loading)
      :ok = :peer.call(node, __MODULE__, :load, [modules], @loading)
      {:ok, node}
    end
  end

  @doc "Stops the second VM."
  @spec stop(t()) :: :ok
  def stop(peer), do: Keeper.stop(peer.keeper)

  @doc "Loads more modules, and gives the names of those for which that worked."
  @spec add(t(), [{module(), binary()}]) :: [module()]
  def add(peer, modules), do: Keeper.add(peer.keeper, modules)

  @doc "Calls a function of Sequent in the second VM. If that blocks the VM, the result is `otherwise`."
  @spec call(t(), {module(), atom(), [term()]}, otherwise :: term()) :: term()
  def call(peer, call, otherwise) do
    case Keeper.call(peer.keeper, call) do
      {:ok, result} -> result
      :blocked -> otherwise
    end
  end

  @doc "Runs functions on inputs. The result has a list of outcomes for each function."
  @spec run(t(), [{mfa(), [[term()]]}]) :: [[Runner.outcome()]]
  def run(peer, work) do
    one_by_one(work, :limit, &Keeper.call(peer.keeper, {__MODULE__, :perform, [[], &1]}))
  end

  @doc """
  Runs functions on inputs, with both versions. The result has a list of pairs for each function.

  `reachable` lists the modules that the functions can reach. No other module is exchanged, which saves time.
  """
  @spec both(t(), [{mfa(), [[term()]]}], [module()]) :: [[pair()]]
  def both(peer, work, reachable) do
    sides =
      for side <- [:new, :old],
          do: peer.versions[side] |> Map.take(reachable) |> Map.to_list()

    one_by_one(
      work,
      {:limit, :limit},
      &Keeper.call(peer.keeper, {__MODULE__, :sides, [sides, &1]})
    )
  end

  # When one of several functions has blocked the VM, each of them gets another try on its own.
  defp one_by_one(work, stopped, ask) do
    case {ask.(work), work} do
      {{:ok, outcomes}, _} -> outcomes
      {:blocked, [{_, inputs}]} -> [Enum.map(inputs, fn _ -> stopped end)]
      {:blocked, _} -> Enum.flat_map(work, &one_by_one([&1], stopped, ask))
    end
  end

  @doc """
  Do the versions differ on this input?

  A call that was stopped says nothing. Neither do functions, processes and references, or expressions, which are references since
  Erlang/OTP 28. What is around them in a value is compared. Two calls that raise count as the same, whatever they raise.

      iex> Sequent.Peer.differ?({{:returned, 1}, {:returned, 1.0}})
      true
      iex> Sequent.Peer.differ?({{:raised, :error, :a}, {:raised, :error, :b}})
      false
      iex> Sequent.Peer.differ?({{:returned, 1}, :limit})
      false
      iex> Sequent.Peer.differ?({{:returned, {1, make_ref()}}, {:returned, {1, make_ref()}}})
      false
      iex> Sequent.Peer.differ?({{:returned, {1, make_ref()}}, {:returned, {2, make_ref()}}})
      true
  """
  @spec differ?(pair()) :: boolean()
  def differ?({{:returned, a}, {:returned, b}}), do: a !== b and visible(a) !== visible(b)
  def differ?({{:returned, _}, {:raised, _, _}}), do: true
  def differ?({{:raised, _, _}, {:returned, _}}), do: true
  def differ?(_), do: false

  # The value with a mark for each part that says nothing. A map with such a part in a key is one as a whole, because its order says
  # nothing either.
  @hidden :"$hidden"

  defp visible(term)
       when is_function(term) or is_pid(term) or is_port(term) or is_reference(term), do: @hidden

  defp visible({:re_pattern, _, _, _, _}), do: @hidden
  defp visible([head | tail]), do: [visible(head) | visible(tail)]

  defp visible(term) when is_tuple(term),
    do: term |> Tuple.to_list() |> visible() |> List.to_tuple()

  defp visible(term) when is_map(term) do
    if Enum.all?(Map.keys(term), &(visible(&1) === &1)),
      do: Map.new(Map.to_list(term), fn {key, value} -> {key, visible(value)} end),
      else: @hidden
  end

  defp visible(term), do: term

  # The code path knows this also when the loaded module has no file, as with `mix test --cover`.
  defp folder(module), do: ~c"#{module}.beam" |> :code.where_is_file() |> Path.dirname()

  defp by_module(binaries) do
    Map.new(binaries, fn binary ->
      {:ok, {module, _}} = :beam_lib.version(binary)
      {module, binary}
    end)
  end

  # Without readable debug information the module is used as it is, and its private functions cannot be called.
  defp exported(binary) do
    with {:ok, {module, [debug_info: {:debug_info_v1, backend, data}]}} <-
           :beam_lib.chunks(binary, [:debug_info]),
         {:ok, forms} <- backend.debug_info(:erlang_v1, module, data, []),
         {:ok, _, compiled} <- compile(forms) do
      compiled
    else
      _ -> binary
    end
  end

  defp compile(forms) do
    case :compile.forms(forms, [:export_all, :nowarn_export_all]) do
      {:ok, module, binary, _} -> {:ok, module, binary}
      other -> other
    end
  end

  # -- In the second VM --------------------------------------------------------------------------

  @doc false
  @spec prepare() :: :ok
  def prepare do
    {:ok, _} = :application.ensure_all_started(:elixir)
    sink = spawn(fn -> sink() end)
    Process.unregister(:standard_error)
    Process.register(sink, :standard_error)
    :ok
  end

  # Takes what is printed and drops it.
  defp sink do
    receive do
      {:io_request, from, reference, request} ->
        send(
          from,
          {:io_reply, reference,
           if(elem(request, 0) == :put_chars, do: :ok, else: {:error, :enotsup})}
        )

      _ ->
        :ok
    end

    sink()
  end

  @doc false
  @spec load([{module(), binary() | nil}]) :: :ok
  def load(modules) do
    for {module, binary} <- modules do
      :code.purge(module)

      if binary,
        do: {:module, _} = :code.load_binary(module, ~c"sequent", binary),
        else: :code.delete(module)
    end

    :ok
  end

  # Both versions have to run in the same VM.
  @doc false
  @spec sides([[{module(), binary() | nil}]], [{mfa(), [[term()]]}]) :: [[pair()]]
  def sides(versions, work) do
    [new, old] = Enum.map(versions, &perform(&1, work))
    Enum.zip_with(new, old, &Enum.zip/2)
  end

  @doc false
  @spec perform([{module(), binary() | nil}], [{mfa(), [[term()]]}]) :: [[Runner.outcome()]]
  def perform(modules, work) do
    load(modules)
    sink = Process.whereis(:standard_error)

    for {{module, name, _}, inputs} <- work do
      Runner.each(inputs, fn arguments ->
        Process.group_leader(self(), sink)
        apply(module, name, arguments)
      end)
    end
  end
end
