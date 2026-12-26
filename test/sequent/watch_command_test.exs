defmodule Sequent.WatchCommandTest do
  use ExUnit.Case, async: true

  alias Sequent.Test.Repository

  @moduletag :tmp_dir

  @cart """
  defmodule Cart do
    use Sequent

    @ensures result >= 0
    @spec total([non_neg_integer()]) :: integer()
    def total([]), do: 0
    def total([price | rest]), do: price + total(rest)
  end
  """

  @fee "defmodule Fee do\n  use Sequent\n  @spec take(integer()) :: integer()\n  def take(x), do: div(x, 10)\nend\n"

  # Everything that the command writes until it waits again, or until it ends.
  defp said(port, lines \\ []) do
    receive do
      {^port, {:data, {_, "Done in " <> _}}} -> lines |> Enum.reverse() |> Enum.join("\n")
      {^port, {:data, {_, line}}} -> said(port, [line | lines])
      {^port, {:exit_status, code}} -> {code, lines |> Enum.reverse() |> Enum.join("\n")}
    after
      60_000 -> flunk("no answer after:\n#{lines |> Enum.reverse() |> Enum.join("\n")}")
    end
  end

  defp start(folder, arguments) do
    port =
      Port.open({:spawn_executable, System.find_executable("mix")}, [
        :binary,
        :exit_status,
        :stderr_to_stdout,
        line: 10_000,
        args: ["sequent", "--watch" | arguments],
        cd: folder,
        env: [
          {~c"ERL_LIBS", :sequent |> :code.lib_dir() |> Path.dirname() |> to_charlist()},
          {~c"MIX_ENV", ~c"dev"},
          {~c"MIX_BUILD_PATH", false},
          {~c"MIX_DEPS_PATH", false}
        ]
      ])

    {:os_pid, pid} = Port.info(port, :os_pid)
    # The shell knows `kill` where there is no program of that name.
    on_exit(fn ->
      System.cmd("/bin/sh", ["-c", "kill $1", "sh", "#{pid}"], stderr_to_stdout: true)
    end)

    port
  end

  test "checks again after each change, and says what is new", %{tmp_dir: folder} do
    Repository.create(folder, [{"main", nil, %{"lib/cart.ex" => @cart, "lib/fee.ex" => @fee}}])
    cart = Path.join(folder, "lib/cart.ex")
    port = start(folder, [])

    first = said(port)
    assert first =~ "keeps its @ensures  1 proved"
    refute first =~ "as before"

    File.write!(cart, String.replace(@cart, "price + total", "price - total"))
    wrong = said(port)
    assert wrong =~ ~r/^\d\d:\d\d:\d\d  lib\/cart.ex changed$/m
    assert wrong =~ "refuted    Cart.total/1 keeps its @ensures"
    assert wrong =~ "4 answers as before"
    refute wrong =~ "Fee"

    # What is wrong elsewhere is not said again.
    File.write!(Path.join(folder, "lib/fee.ex"), "# a comment\n" <> @fee)
    other = said(port)
    assert other =~ "5 answers as before"
    assert other =~ "keeps its @ensures  1 refuted"

    File.write!(cart, String.replace(@cart, "price + total", "prices + total"))
    assert said(port) =~ "undefined variable \"prices\""

    File.write!(cart, @cart)
    assert said(port) =~ "proved     Cart.total/1 keeps its @ensures"

    File.write!(Path.join(folder, "mix.lock"), "%{}\n")
    assert {3, last} = said(port)
    assert last =~ "aborted    mix.lock changed. Start `mix sequent --watch` again."
  end
end
