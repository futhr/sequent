defmodule Sequent.Engine.Command do
  @moduledoc """
  Starts external programs so that none of them outlives its work.

  A program gets an empty environment and an explicit argument list. No shell is involved. Its
  output is collected with a time limit, and it is killed when the limit passes.
  """

  @type result :: {:ok, output :: binary(), status :: non_neg_integer()} | {:error, :timeout}

  @doc "Runs a program to its end and returns its output, standard error included."
  @spec run(Path.t(), [String.t()], timeout_ms :: pos_integer()) :: result()
  def run(path, args, timeout) do
    port = open(path, args)
    collect(port, [], deadline(timeout))
  end

  @doc "Opens a port to a program."
  @spec open(Path.t(), [String.t()]) :: port()
  def open(path, args) do
    Port.open({:spawn_executable, path}, [
      :binary,
      :exit_status,
      :hide,
      :stderr_to_stdout,
      args: args,
      cd: System.tmp_dir!(),
      env: for({name, _} <- System.get_env(), do: {String.to_charlist(name), false})
    ])
  end

  @doc "Ends the program behind a port, also when it is busy."
  @spec kill(port()) :: :ok
  def kill(port) do
    pid = with {:os_pid, pid} <- Port.info(port, :os_pid), do: pid
    if pid, do: System.cmd("kill", ["-9", "#{pid}"], stderr_to_stdout: true)
    if Port.info(port), do: close(port)
    drop_messages(port)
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
