defmodule Sequent.Runner do
  @moduledoc """
  Runs a function on the real VM, in a process of its own and within limits.

  The limits are on memory and on reductions, which the VM counts. So a busy machine does not change the outcome. A
  clock only guards against a call that is stuck in native code.

  Only pure functions should be run. The caller decides that with `Sequent.Purity`.
  """

  # The text of an error can hold a whole value.
  @longest_text 400

  @type outcome :: {:returned, term()} | {:raised, kind :: atom(), reason :: term()} | :limit

  @reductions 1_000_000
  @heap_words 8_000_000
  @guard 10_000
  @poll 5
  @trial_guard 1_000
  @most_limits 4

  @doc """
  Calls a function.

  `:limit` means that the call used too much memory or too many steps. That says nothing about the function.

  Options: `:reductions`, `:heap_words` and `:guard`, a time in milliseconds, for the limits, and `:describe`. With `describe: true` the reason of an error is
  its text. The text is made inside the same limits, because the project can have code of its own for that.

      iex> Sequent.Runner.run(fn -> 1 + 1 end)
      {:returned, 2}
      iex> Sequent.Runner.run(fn -> Enum.each(Stream.cycle([1]), & &1) end)
      :limit
      iex> Sequent.Runner.run(fn -> Integer.pow(2, 1_000_000_000) end)
      :limit
      iex> {:raised, :error, %ArithmeticError{}} = Sequent.Runner.run(fn -> div(1, String.length("")) end)
      iex> Sequent.Runner.run(fn -> raise "no" end, describe: true)
      {:raised, :error, "RuntimeError: no"}
      iex> Sequent.Runner.run(fn -> throw(:out) end, describe: true)
      {:raised, :throw, ":out"}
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
    describe? = Keyword.get(opts, :describe, false)

    {pid, monitor} =
      :erlang.spawn_opt(
        fn -> send(parent, {tag, attempt(fun, describe?), reductions(self())}) end,
        [
          :monitor,
          max_heap_size: heap
        ]
      )

    wait(
      pid,
      monitor,
      tag,
      limit,
      System.monotonic_time(:millisecond) + Keyword.get(opts, :guard, @guard)
    )
  end

  @doc """
  Calls a function with each of some inputs, for a trial with random arguments.

  After a few calls that reached a limit, the rest are not made and count as `:limit` too. Such a function takes long for
  many inputs, and one that is busy with large numbers can only be stopped by the clock.

      iex> Sequent.Runner.each([1, 2], &(&1 + 1))
      [{:returned, 2}, {:returned, 3}]
  """
  @spec each([input], (input -> term())) :: [outcome()] when input: term()
  def each(inputs, fun) do
    {outcomes, _} =
      Enum.map_reduce(inputs, 0, fn
        _, @most_limits ->
          {:limit, @most_limits}

        input, limits ->
          outcome = run(fn -> fun.(input) end, describe: true, guard: @trial_guard)
          {outcome, if(outcome == :limit, do: limits + 1, else: limits)}
      end)

    outcomes
  end

  defp attempt(fun, describe?) do
    {:returned, fun.()}
  rescue
    # A number or a text that does not fit in memory says nothing about the function either.
    SystemLimitError -> :limit
    exception -> {:raised, :error, if(describe?, do: describe(exception), else: exception)}
  catch
    kind, reason -> {:raised, kind, if(describe?, do: short(inspect(reason)), else: reason)}
  end

  defp describe(%module{} = exception),
    do:
      short(
        "#{inspect(module)}: #{exception |> Exception.message() |> String.split() |> Enum.join(" ")}"
      )

  defp short(text) do
    if String.length(text) > @longest_text,
      do: String.slice(text, 0, @longest_text) <> "...",
      else: text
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
