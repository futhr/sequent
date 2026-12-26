defmodule Sequent.Runner do
  @moduledoc """
  Runs a function on the real VM, in a process of its own and within limits.

  The limits are on memory and on reductions, which the VM counts. So a busy machine does not change the outcome. A
  clock only guards against a call that is busy in native code, and it does not run while the call is waiting. A call that
  waits for a module to be loaded has done nothing wrong.

  A result that is very large when nothing in it is shared counts as a limit too, see `Sequent.Size`.

  Only pure functions should be run. The caller decides that with `Sequent.Purity`.
  """

  # The text of an error can hold a whole value.
  @longest_text 400

  alias Sequent.Size

  @type outcome :: {:returned, term()} | {:raised, kind :: atom(), reason :: term()} | :limit

  @reductions 1_000_000
  @heap_words 8_000_000
  @guard 10_000
  # Whatever a call is doing, after this time it is stopped.
  @longest_wait 60_000
  @poll 5
  # A process that is still there so long after it was stopped is busy in native code.
  @stopping 1_000
  # In words, for what a call gives back.
  @largest 500_000
  @trial_guard 1_000
  @most_limits 3

  @doc """
  Calls a function.

  `:limit` means that the call used too much memory or too many steps. That says nothing about the function.

  Options: `:reductions`, `:heap_words`, `:guard`, a working time in milliseconds, and `:longest_wait`, a time on the clock,
  for the limits, and `:describe`. With `describe: true` the reason of an error is
  its text. The text is made inside the same limits, because the project can have code of its own for that.

      iex> Sequent.Runner.run(fn -> 1 + 1 end)
      {:returned, 2}
      iex> Sequent.Runner.run(fn -> Enum.each(Stream.cycle([1]), & &1) end)
      :limit
      iex> Sequent.Runner.run(fn -> Integer.pow(2, 1_000_000_000) end)
      :limit
      iex> {:raised, :error, %ArithmeticError{}} = Sequent.Runner.run(fn -> div(1, String.length("")) end)
      iex> Sequent.Runner.run(fn -> Enum.reduce(1..100, [], fn _, t -> {t, t} end) end)
      :limit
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

    # An alias, so that what arrives when nobody waits any more is dropped.
    tag = :erlang.alias()
    describe? = Keyword.get(opts, :describe, false)

    {pid, monitor} =
      :erlang.spawn_opt(
        fn -> send(tag, {tag, attempt(fun, describe?), reductions(self())}) end,
        [
          :monitor,
          max_heap_size: heap
        ]
      )

    now = System.monotonic_time(:millisecond)

    call = %{
      pid: pid,
      monitor: monitor,
      tag: tag,
      limit: limit,
      guard: Keyword.get(opts, :guard, @guard),
      last: now + Keyword.get(opts, :longest_wait, @longest_wait)
    }

    outcome = wait(call, 0, now)
    Process.demonitor(monitor, [:flush])
    :erlang.unalias(tag)
    drop(tag)
    outcome
  end

  @doc """
  Is there a call in this VM that could not be stopped?

  A native operation cannot be interrupted, and comparing two values that share their parts can take longer than anybody lives. Such a call
  takes one scheduler with it. Whoever started this VM should then start another one, as `Sequent.Peer` does.
  """
  @spec stuck?() :: boolean()
  def stuck?, do: :persistent_term.get({__MODULE__, :stuck}, false)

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
    small({:returned, fun.()})
  rescue
    # A number or a text that does not fit in memory says nothing about the function either.
    SystemLimitError -> :limit
    exception -> small({:raised, :error, if(describe?, do: describe(exception), else: exception)})
  catch
    kind, reason ->
      small({:raised, kind, if(describe?, do: short(inspect(reason)), else: reason)})
  end

  # The outcome is copied to whoever waits for it.
  defp small(outcome), do: if(Size.within?(outcome, @largest), do: outcome, else: :limit)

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

  # `worked` is the time in which the call did something, up to the last look at it.
  defp wait(%{tag: tag, monitor: monitor} = call, worked, looked) do
    receive do
      {^tag, outcome, used} -> if used > call.limit, do: :limit, else: outcome
      {:DOWN, ^monitor, _, _, _} -> :limit
    after
      @poll ->
        look(call)
        looked(call, worked, looked)
    end
  end

  # A call answers when its turn is over. With large numbers that can take long, and in the worst case it never does. So
  # another process asks.
  defp look(%{pid: pid, tag: tag}),
    do: spawn(fn -> send(tag, {tag, :seen, Process.info(pid, [:status, :reductions])}) end)

  defp looked(%{tag: tag, monitor: monitor} = call, worked, looked) do
    receive do
      {^tag, :seen, info} ->
        now = System.monotonic_time(:millisecond)
        # Without an answer the call has ended, and its result is on the way.
        worked = if info[:status] in [:waiting, nil], do: worked, else: worked + now - looked

        if (info[:reductions] || 0) > call.limit or worked > call.guard or now > call.last,
          do: stop(call),
          else: wait(call, worked, now)

      {^tag, outcome, used} ->
        if used > call.limit, do: :limit, else: outcome

      {:DOWN, ^monitor, _, _, _} ->
        :limit
    after
      max(call.guard - worked, @poll) -> stop(call)
    end
  end

  # The answer can arrive while the process is being stopped. It took too long, so it is dropped.
  defp stop(%{pid: pid, monitor: monitor}) do
    Process.exit(pid, :kill)

    receive do
      {:DOWN, ^monitor, _, _, _} -> :limit
    after
      @stopping ->
        :persistent_term.put({__MODULE__, :stuck}, true)
        :limit
    end
  end

  defp drop(tag) do
    receive do
      {^tag, _, _} -> drop(tag)
    after
      0 -> :ok
    end
  end

  defp reductions(pid) do
    case Process.info(pid, :reductions) do
      {:reductions, count} -> count
      nil -> 0
    end
  end
end
