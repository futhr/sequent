defmodule Sequent.Peer.Keeper do
  @moduledoc """
  Holds the second VM, and replaces it when code of the project has blocked it.

  One call that is busy in native code and cannot be stopped is enough: that VM soon answers nobody. Several checks use it at the same
  time, and from outside nobody can see whose call it was. So a new VM is started, and each check does its work once more, now one
  after the other and alone. Whoever blocks the VM while it is alone was it. Its calls then count as stopped, and one more VM is
  started for the others.
  """

  use GenServer

  alias Sequent.Engine.Command

  # A VM that has nothing else to do answers within milliseconds, and a very busy machine is still much faster than this.
  @patience 5_000
  # How often somebody who waits asks whether the VM is still there.
  @every 500
  # Long enough for thousands of calls that each use up their limit.
  @longest 600_000

  @typedoc "A function of Sequent that is called in the second VM."
  @type call :: {module(), atom(), [term()]}
  @type start :: (-> {:ok, pid()} | {:error, term()})

  @doc """
  Starts the VM with a function that gives its `:peer` process.

  `:patience` is how long it may take to answer, in milliseconds.
  """
  @spec start(start(), keyword()) :: {:ok, pid()} | {:error, term()}
  def start(start, opts \\ []) do
    case GenServer.start(__MODULE__, {start, opts}) do
      {:ok, keeper} -> {:ok, keeper}
      {:error, {:not_started, problem}} -> {:error, problem}
      {:error, problem} -> {:error, problem}
    end
  end

  @doc "Stops the VM, also when it is blocked."
  @spec stop(pid()) :: :ok
  def stop(keeper), do: GenServer.stop(keeper, :normal, :infinity)

  @doc "Calls a function in the VM. `:blocked` means that this call has blocked it, and that there is a new one now."
  @spec call(pid(), call()) :: {:ok, term()} | :blocked
  def call(keeper, call) do
    vm = GenServer.call(keeper, :vm, :infinity)

    case ask(vm, call) do
      {:ok, {result, false}} ->
        {:ok, result}

      # The result is there, but a call before it is still busy.
      {:ok, {result, true}} ->
        GenServer.call(keeper, {:replace, vm.number}, :infinity)
        {:ok, result}

      :blocked ->
        GenServer.call(keeper, {:alone, vm.number, call}, :infinity)
    end
  end

  @doc "Loads modules, now and in each VM that comes later. Gives the names of those for which that worked."
  @spec add(pid(), [{module(), binary()}]) :: [module()]
  def add(keeper, modules), do: GenServer.call(keeper, {:add, modules}, :infinity)

  @doc "The number of the VM in the operating system."
  @spec os_pid(pid()) :: pos_integer()
  def os_pid(keeper), do: GenServer.call(keeper, :vm, :infinity).os_pid

  @doc false
  @spec perform(module(), atom(), [term()]) :: {term(), boolean()}
  def perform(module, name, arguments),
    do: {apply(module, name, arguments), Sequent.Runner.stuck?()}

  # -- The process -------------------------------------------------------------------------------

  @impl GenServer
  def init({start, opts}) do
    Process.flag(:trap_exit, true)

    state = %{
      start: start,
      patience: Keyword.get(opts, :patience, @patience),
      added: %{},
      vm: nil
    }

    case new(state, 1) do
      {:ok, state} -> {:ok, state}
      {:error, problem} -> {:stop, {:not_started, problem}}
    end
  end

  @impl GenServer
  def handle_call(:vm, _, state), do: {:reply, state.vm, state}

  def handle_call({:replace, number}, _, state), do: {:reply, :ok, replaced(state, number)}

  def handle_call({:alone, number, call}, _, state) do
    state = replaced(state, number)

    case ask(state.vm, call) do
      {:ok, {result, blocked?}} ->
        {:reply, {:ok, result}, if(blocked?, do: replaced(state, state.vm.number), else: state)}

      :blocked ->
        {:reply, :blocked, replaced(state, state.vm.number)}
    end
  end

  def handle_call({:add, modules}, _, state) do
    added = Map.merge(state.added, Map.new(modules))

    state = %{state | added: added}

    case ask(state.vm, {Sequent.Twin, :load, [modules]}) do
      {:ok, {names, _}} ->
        {:reply, names, state}

      # Another call has blocked it. The new one has got all of them, and says so once more for these.
      :blocked ->
        state = replaced(state, state.vm.number)
        {:reply, :peer.call(state.vm.node, Sequent.Twin, :load, [modules], @longest), state}
    end
  end

  # The `:peer` process of a VM that was ended.
  @impl GenServer
  def handle_info(_, state), do: {:noreply, state}

  @impl GenServer
  def terminate(_, %{vm: nil}), do: :ok
  def terminate(_, state), do: finish(state.vm)

  # Somebody else may have asked for it first.
  defp replaced(%{vm: %{number: number}} = state, number) do
    finish(state.vm)
    {:ok, state} = new(state, number + 1)
    state
  end

  defp replaced(state, _), do: state

  defp new(state, number) do
    with {:ok, node} <- state.start.() do
      vm = %{
        node: node,
        number: number,
        os_pid: node |> :peer.call(:os, :getpid, [], @longest) |> List.to_integer(),
        patience: state.patience
      }

      # Nothing has been called in it that could block it. So there is no reason to be impatient, however busy the machine is.
      if state.added != %{},
        do: :peer.call(node, Sequent.Twin, :load, [Map.to_list(state.added)], @longest)

      {:ok, %{state | vm: vm}}
    end
  end

  # It is not asked to stop. A blocked VM would not, and one that still answers can hang on the way out. There is nothing in it
  # that has to be saved.
  defp finish(vm) do
    Command.kill_process(vm.os_pid)
    :peer.stop(vm.node)
  catch
    :exit, _ -> :ok
  end

  # -- Asking the VM -----------------------------------------------------------------------------

  # The call is made by a process of its own, so that somebody can look after the VM meanwhile.
  defp ask(vm, {module, name, arguments}) do
    request =
      apart(fn ->
        :peer.call(vm.node, __MODULE__, :perform, [module, name, arguments], @longest)
      end)

    wait(vm, request)
  end

  defp wait(vm, request) do
    case answer(request, @every) do
      {:ok, result} ->
        {:ok, result}

      {:failed, :exit, _, _} ->
        :blocked

      {:failed, kind, reason, stack} ->
        :erlang.raise(kind, reason, stack)

      :none ->
        if answers?(vm) do
          wait(vm, request)
        else
          forget(request)
          :blocked
        end
    end
  end

  # Every scheduler has to take part in this answer. To an easier question a blocked VM can still give one, as long as another
  # scheduler is free, while the call itself waits forever for the one that is stuck.
  defp answers?(vm) do
    request =
      apart(fn ->
        :peer.call(vm.node, :erlang, :statistics, [:garbage_collection], vm.patience)
      end)

    match?({:ok, _}, answer(request, :infinity))
  end

  # Runs something in another process. Its answer goes to an alias, so that a late one is dropped.
  defp apart(fun) do
    tag = :erlang.alias()

    {pid, monitor} =
      spawn_monitor(fn ->
        answer =
          try do
            {:ok, fun.()}
          catch
            kind, reason -> {:failed, kind, reason, __STACKTRACE__}
          end

        send(tag, {tag, answer})
      end)

    %{tag: tag, pid: pid, monitor: monitor}
  end

  defp answer(%{tag: tag, monitor: monitor} = request, timeout) do
    receive do
      {^tag, answer} ->
        forget(request)
        answer

      {:DOWN, ^monitor, _, _, reason} ->
        {:failed, :exit, reason, []}
    after
      timeout -> :none
    end
  end

  defp forget(%{tag: tag, pid: pid, monitor: monitor}) do
    :erlang.unalias(tag)
    Process.exit(pid, :kill)
    Process.demonitor(monitor, [:flush])

    receive do
      {^tag, _} -> :ok
    after
      0 -> :ok
    end
  end
end
