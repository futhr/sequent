defmodule Sequent.Runner do
  @moduledoc """
  Runs a function on the real VM, in a process of its own and within limits.

  The limits are on memory and on reductions, which the VM counts. So a busy machine does not change the outcome. A
  clock only guards against a call that is stuck in native code.

  Only pure functions should be run. The caller decides that with `Sequent.Purity`.
  """

  @type outcome :: {:returned, term()} | {:raised, kind :: atom(), reason :: term()} | :limit

  @reductions 1_000_000
  @heap_words 8_000_000
  @guard 10_000
  @poll 5

  @doc """
  Calls a function.

  `:limit` means that the call used too much memory or too many steps. That says nothing about the function.

      iex> Sequent.Runner.run(fn -> 1 + 1 end)
      {:returned, 2}
      iex> Sequent.Runner.run(fn -> Enum.each(Stream.cycle([1]), & &1) end)
      :limit
      iex> Sequent.Runner.run(fn -> Integer.pow(2, 1_000_000_000) end)
      :limit
      iex> {:raised, :error, %ArithmeticError{}} = Sequent.Runner.run(fn -> div(1, String.length("")) end)
  """
  @spec run((-> term()), keyword()) :: outcome()
  def run(fun, opts \\ []) do
    limit = Keyword.get(opts, :reductions, @reductions)

    heap = %{
      size: Keyword.get(opts, :heap_words, @heap_words),
      kill: true,
      error_logger: false,
      include_shared_binaries: true
    }

    parent = self()
    tag = make_ref()

    {pid, monitor} =
      :erlang.spawn_opt(fn -> send(parent, {tag, attempt(fun), reductions(self())}) end, [
        :monitor,
        max_heap_size: heap
      ])

    wait(pid, monitor, tag, limit, System.monotonic_time(:millisecond) + @guard)
  end

  defp attempt(fun) do
    {:returned, fun.()}
  rescue
    # A number or a text that does not fit in memory says nothing about the function either.
    SystemLimitError -> :limit
    exception -> {:raised, :error, exception}
  catch
    kind, reason -> {:raised, kind, reason}
  end

  defp wait(pid, monitor, tag, limit, guard) do
    receive do
      {^tag, outcome, used} ->
        Process.demonitor(monitor, [:flush])
        if used > limit, do: :limit, else: outcome

      {:DOWN, ^monitor, _, _, _} ->
        :limit
    after
      @poll ->
        if reductions(pid) > limit or System.monotonic_time(:millisecond) > guard,
          do: stop(pid, monitor, tag),
          else: wait(pid, monitor, tag, limit, guard)
    end
  end

  # The answer can arrive while the process is being stopped. It took too long, so it is dropped.
  defp stop(pid, monitor, tag) do
    Process.exit(pid, :kill)

    receive do
      {:DOWN, ^monitor, _, _, _} -> :ok
    end

    receive do
      {^tag, _, _} -> :limit
    after
      0 -> :limit
    end
  end

  defp reductions(pid) do
    case Process.info(pid, :reductions) do
      {:reductions, count} -> count
      nil -> 0
    end
  end
end
