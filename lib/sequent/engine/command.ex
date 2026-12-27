defmodule Sequent.Engine.Command do
  @moduledoc """
  Starts external programs so that none of them outlives its work.

  A program gets an empty environment and an explicit argument list, unless it is told otherwise. No shell is
  involved in starting it. Its output is collected with a time limit, and it is killed when the limit passes.
  """

  @type result ::
          {:ok, output :: binary(), status :: non_neg_integer()}
          | {:error, :timeout | {:start, atom()}}

  @doc """
  Runs a program to its end and returns its output, standard error included.

  Options: `:folder`, where it runs, a temporary folder by default; and `:environment`, a list of changes to the
  environment of this VM. Without that list the program gets none of it.
  """
  @spec run(Path.t(), [String.t()], timeout_ms :: pos_integer(), keyword()) :: result()
  def run(path, args, timeout, opts \\ []) do
    with {:ok, port} <- open(path, args, opts), do: collect(port, [], deadline(timeout))
  end

  @doc """
  Opens a port to a program. The options are those of `run/4`. When the system has no room for one more program or open file, this gives
  its reason, such as `:emfile`.
  """
  @spec open(Path.t(), [String.t()], keyword()) :: {:ok, port()} | {:error, {:start, atom()}}
  def open(path, args, opts \\ []) do
    port =
      Port.open({:spawn_executable, path}, [
        :binary,
        :exit_status,
        :hide,
        :stderr_to_stdout,
        args: args,
        cd: Keyword.get_lazy(opts, :folder, &temporary/0),
        env: opts |> Keyword.get_lazy(:environment, &nothing/0) |> Enum.map(&variable/1)
      ])

    {:ok, port}
  rescue
    error in ErlangError -> {:error, {:start, error.original}}
  end

  defp nothing, do: for({name, _} <- System.get_env(), do: {name, nil})

  defp variable({name, nil}), do: {String.to_charlist(name), false}
  defp variable({name, value}), do: {String.to_charlist(name), String.to_charlist(value)}

  @doc """
  Unties the calling process from a port, and gives a monitor for it.

  A program that dies while something is written to it closes its port with an error, and that would end the process as
  well. From here on it gets a message instead. When the process ends, the port is still closed.
  """
  @spec detach(port()) :: reference()
  def detach(port) do
    owner = self()

    spawn(fn ->
      Process.monitor(owner)
      Port.monitor(port)

      receive do
        {:DOWN, _, :process, _, _} -> close(port)
        {:DOWN, _, :port, _, _} -> :ok
      end
    end)

    monitor = Port.monitor(port)
    Process.unlink(port)
    monitor
  end

  @doc """
  The folder for temporary files.

  It is looked up once. A lookup, like most work with files, goes through a single process of the VM, and there workers that
  run at the same time would wait for each other.
  """
  @spec temporary() :: Path.t()
  def temporary, do: once({:temporary, System.get_env("TMPDIR")}, &System.tmp_dir!/0)

  @doc """
  A name for something temporary that no other run has used.

  A run that was killed leaves its files behind, and the system gives the number of its process to a later one. So this is random.
  """
  @spec unused_name() :: String.t()
  def unused_name, do: Base.encode16(:crypto.strong_rand_bytes(12), case: :lower)

  @doc "The value of a function that gives the same one for as long as the VM runs. It is called once for each key."
  @spec once(term(), (-> value)) :: value when value: term()
  def once(key, fun) do
    case :persistent_term.get({__MODULE__, key}, nil) do
      nil ->
        value = fun.()
        :persistent_term.put({__MODULE__, key}, value)
        value

      value ->
        value
    end
  end

  @doc "Ends the program behind a port, also when it is busy."
  @spec kill(port()) :: :ok
  def kill(port) do
    pid = with {:os_pid, pid} <- Port.info(port, :os_pid), do: pid

    if pid, do: kill_process(pid)
    if Port.info(port), do: close(port)
    drop_messages(port)
  end

  @doc "Ends a program by its number in the operating system."
  @spec kill_process(pos_integer()) :: :ok
  def kill_process(number) do
    # A small Linux image has no program with the name `kill`. Every `sh` has it built in.
    System.cmd("/bin/sh", ["-c", "kill -9 $1", "sh", "#{number}"], stderr_to_stdout: true)
    :ok
  end

  @doc "A point in monotonic time, some milliseconds from now."
  @spec deadline(non_neg_integer()) :: integer()
  def deadline(timeout), do: System.monotonic_time(:millisecond) + timeout

  @doc "Milliseconds until a deadline, and 0 when it has passed."
  @spec remaining(integer()) :: non_neg_integer()
  def remaining(deadline), do: max(deadline - System.monotonic_time(:millisecond), 0)

  defp collect(port, output, deadline) do
    receive do
      {^port, {:data, data}} -> collect(port, [output, data], deadline)
      {^port, {:exit_status, status}} -> {:ok, IO.iodata_to_binary(output), status}
    after
      remaining(deadline) ->
        kill(port)
        {:error, :timeout}
    end
  end

  # The program can end between the check and the call.
  defp close(port) do
    Port.close(port)
  rescue
    ArgumentError -> true
  end

  defp drop_messages(port) do
    receive do
      {^port, _} -> drop_messages(port)
    after
      0 -> :ok
    end
  end
end
