defmodule Sequent.Peer.Standby do
  @moduledoc """
  Prepares a fresh VM for the next check in watch mode.

  Each VM serves one check. As soon as a caller takes it, the server starts another
  so later checks can't see modules loaded by the previous run.
  """

  use GenServer

  alias Sequent.Peer

  @doc "Starts a standby VM with the compiled modules on `paths`."
  @spec start_link([Path.t()]) :: GenServer.on_start()
  def start_link(paths), do: GenServer.start_link(__MODULE__, paths)

  @doc "Waits for the VM and transfers responsibility for stopping it to the caller."
  @spec take(pid()) :: {:ok, Peer.t()} | {:error, term()}
  def take(spare), do: GenServer.call(spare, :take, :infinity)

  @doc "Stops the server and any VM still on standby."
  @spec stop(pid()) :: :ok
  def stop(spare), do: GenServer.stop(spare, :normal, :infinity)

  @impl GenServer
  def init(paths) do
    Process.flag(:trap_exit, true)
    {:ok, %{paths: paths, ready: nil}, {:continue, :start}}
  end

  @impl GenServer
  def handle_continue(:start, state), do: {:noreply, %{state | ready: Peer.start(state.paths)}}

  @impl GenServer
  def handle_call(:take, _, state),
    do: {:reply, state.ready, %{state | ready: nil}, {:continue, :start}}

  # The VM that was taken may stop before this process does.
  @impl GenServer
  def handle_info(_, state), do: {:noreply, state}

  @impl GenServer
  def terminate(_, %{ready: {:ok, peer}}), do: Peer.stop(peer)
  def terminate(_, _), do: :ok
end
