defmodule Sequent.Spare do
  @moduledoc """
  Keeps a second VM ready, so that nobody waits for its start.

  Each one is used once. When it is taken, the next one starts. So code from an earlier check is never there in a later one.
  """

  use GenServer

  alias Sequent.Peer

  @doc "Starts keeping one ready. `paths` are the folders with compiled code that it can use."
  @spec start_link([Path.t()]) :: GenServer.on_start()
  def start_link(paths), do: GenServer.start_link(__MODULE__, paths)

  @doc "Gives the VM that is ready, or waits for it. Whoever takes it has to stop it."
  @spec take(pid()) :: {:ok, Peer.t()} | {:error, term()}
  def take(spare), do: GenServer.call(spare, :take, :infinity)

  @doc "Stops, together with the VM that nobody took."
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
