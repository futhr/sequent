defmodule Sequent.RunnerTest do
  @moduledoc """
  The limits of a call depend on what the call does, and not on how busy the machine is.
  """
  use ExUnit.Case, async: true

  alias Sequent.Runner

  @many 20

  defp forever, do: forever()

  test "a call that waits is not stopped by the clock for working time" do
    assert Runner.run(fn -> Process.sleep(900) end, guard: 600) == {:returned, :ok}
    assert Runner.run(fn -> Process.sleep(5_000) end, guard: 20, longest_wait: 100) == :limit
  end

  # A few calls over a limit end a trial. Calls that had to wait must not do that.
  test "calls that wait at the start do not end a trial" do
    inputs = List.duplicate(1_200, 4) ++ Enum.to_list(1..@many)

    outcomes =
      Runner.each(inputs, fn time -> if time == 1_200, do: Process.sleep(time), else: time end)

    assert Enum.drop(outcomes, 4) == Enum.map(1..@many, &{:returned, &1})
    assert Enum.take(outcomes, 4) == List.duplicate({:returned, :ok}, 4)
  end

  # Each product is one step for the VM, but takes long. All of them together would take minutes.
  test "a call that is busy with large numbers is stopped" do
    large = Integer.pow(7, 20_000)
    product = fn -> Enum.reduce(1..900_000, 1, fn _, _ -> rem(large * large, 10) end) end
    started = System.monotonic_time(:millisecond)
    assert Runner.run(product, guard: 100) == :limit
    assert System.monotonic_time(:millisecond) - started < 5_000
  end

  test "a call that was given up leaves no message behind" do
    for _ <- 1..50, do: Runner.run(fn -> Enum.sum(1..3_000_000) end, reductions: 10)
    for _ <- 1..20, do: Runner.run(fn -> Process.sleep(8) end, longest_wait: 5)
    Process.sleep(50)
    assert Process.info(self(), :messages) == {:messages, []}
  end

  test "the same calls have the same outcomes next to many busy processes" do
    calls = fn ->
      Runner.each([:short, :long, :raise, :memory, :short], fn
        :short -> 1
        :long -> forever()
        :raise -> raise "no"
        :memory -> Enum.to_list(1..100_000_000)
      end)
    end

    quiet = calls.()

    assert [{:returned, 1}, :limit, {:raised, :error, "RuntimeError: no"}, :limit, {:returned, 1}] =
             quiet

    busy = for _ <- 1..(4 * System.schedulers_online()), do: spawn_link(&forever/0)
    assert calls.() == quiet

    for pid <- busy do
      Process.unlink(pid)
      Process.exit(pid, :kill)
    end
  end
end
