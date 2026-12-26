defmodule Sequent.Peer do
  @moduledoc """
  A second VM in which code of the project runs.

  The VM that does the checking never runs that code, and never loads an earlier version of it. What the code prints is
  dropped, so it does not end up between the answers.

  With two versions of the same modules, all inputs run with one version. Then the changed modules are exchanged, and
  the inputs run again. One VM for both matters: the order of keys in a map can differ between two VMs, and would
  look like a difference between the versions.
  """

  alias Sequent.Runner

  @enforce_keys [:node, :versions]
  defstruct [:node, :versions]

  @type side :: :new | :old
  @opaque t :: %__MODULE__{node: pid(), versions: map()}

  @typedoc "What happened to a call in the new and in the old version."
  @type pair :: {Runner.outcome(), Runner.outcome()}

  # Long enough for thousands of calls that each use up their limit.
  @patience 600_000

  @doc """
  Starts the second VM. `paths` are the folders with compiled code that it can use.

  Options for two versions:

    * `:new` and `:old` - the contents of the `.beam` files of each version. The folder of the project must not
      be among `paths` then, or a module that one version lacks would be found there;
    * `:changed` - the modules that have to be exchanged. All others are loaded once. The private functions of these
      modules can be called too: they are compiled once more, from their debug information, with everything exported.
  """
  @spec start([Path.t()], keyword()) :: {:ok, t()} | {:error, term()}
  def start(paths, opts \\ []) do
    {new, old} = {by_module(opts[:new] || []), by_module(opts[:old] || [])}
    changed = Keyword.get(opts, :changed, [])
    exchanged = fn side -> Map.new(changed, &{&1, side[&1] && exported(side[&1])}) end

    # Logs would go to standard output, which carries the answers.
    options = %{connection: :standard_io, args: [~c"-kernel", ~c"logger_level", ~c"none"]}

    with {:ok, node, _} <- :peer.start(options) do
      # Elixir's own applications, such as Logger and Mix, lie next to each other.
      elixir =
        [folder(Kernel), "..", "..", "*", "ebin"]
        |> Path.join()
        |> Path.wildcard()
        |> Enum.map(&Path.expand/1)

      paths = Enum.uniq([folder(__MODULE__) | elixir ++ paths])
      :ok = :peer.call(node, :code, :add_paths, [Enum.map(paths, &to_charlist/1)])
      :ok = :peer.call(node, __MODULE__, :prepare, [])

      :ok =
        :peer.call(
          node,
          __MODULE__,
          :load,
          [new |> Map.drop(changed) |> Map.to_list()],
          @patience
        )

      {:ok, %__MODULE__{node: node, versions: %{new: exchanged.(new), old: exchanged.(old)}}}
    end
  end

  @doc "Stops the second VM."
  @spec stop(t()) :: :ok
  def stop(peer), do: :peer.stop(peer.node)

  @doc "Loads more modules, and gives the names of those for which that worked."
  @spec add(t(), [{module(), binary()}]) :: [module()]
  def add(peer, modules), do: :peer.call(peer.node, Sequent.Twin, :load, [modules], @patience)

  @doc "Calls a function of Sequent in the second VM."
  @spec call(t(), module(), atom(), [term()]) :: term()
  def call(peer, module, name, arguments),
    do: :peer.call(peer.node, module, name, arguments, @patience)

  @doc "Runs functions on inputs. The result has a list of outcomes for each function."
  @spec run(t(), [{mfa(), [[term()]]}]) :: [[Runner.outcome()]]
  def run(peer, work), do: :peer.call(peer.node, __MODULE__, :perform, [[], work], @patience)

  @doc """
  Runs functions on inputs, with both versions. The result has a list of pairs for each function.

  `reachable` lists the modules that the functions can reach. No other module is exchanged, which saves time.
  """
  @spec both(t(), [{mfa(), [[term()]]}], [module()]) :: [[pair()]]
  def both(peer, work, reachable) do
    [new, old] =
      for side <- [:new, :old] do
        modules = peer.versions[side] |> Map.take(reachable) |> Map.to_list()
        :peer.call(peer.node, __MODULE__, :perform, [modules, work], @patience)
      end

    Enum.zip_with(new, old, &Enum.zip/2)
  end

  @doc """
  Do the versions differ on this input?

  A call that was stopped says nothing, and neither does a value with a function, a process or a reference in it. Two
  calls that raise count as the same, whatever they raise.

      iex> Sequent.Peer.differ?({{:returned, 1}, {:returned, 1.0}})
      true
      iex> Sequent.Peer.differ?({{:raised, :error, :a}, {:raised, :error, :b}})
      false
      iex> Sequent.Peer.differ?({{:returned, 1}, :limit})
      false
  """
  @spec differ?(pair()) :: boolean()
  def differ?({{:returned, a}, {:returned, b}}), do: a !== b and comparable?(a) and comparable?(b)
  def differ?({{:returned, _}, {:raised, _, _}}), do: true
  def differ?({{:raised, _, _}, {:returned, _}}), do: true
  def differ?(_), do: false

  defp comparable?(term)
       when is_function(term) or is_pid(term) or is_port(term) or is_reference(term), do: false

  defp comparable?([head | tail]), do: comparable?(head) and comparable?(tail)
  defp comparable?(term) when is_tuple(term), do: term |> Tuple.to_list() |> comparable?()
  defp comparable?(term) when is_map(term), do: term |> Map.to_list() |> comparable?()
  defp comparable?(_), do: true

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
