defmodule Sequent.Test.FakeEngine do
  @moduledoc """
  Small shell scripts that stand in for cvc5 or Ethos and misbehave on purpose.
  """

  import ExUnit.Callbacks, only: [on_exit: 1]

  @doc "Writes a script and returns its path. The script is removed after the test."
  @spec script(String.t()) :: Path.t()
  def script(body) do
    name = "fake-engine-#{System.pid()}-#{System.unique_integer([:positive])}"
    path = Path.join(System.tmp_dir!(), name)
    File.write!(path, "#!/bin/sh\n" <> body <> "\n")
    File.chmod!(path, 0o755)
    on_exit(fn -> File.rm(path) end)
    path
  end

  @doc """
  An engine that never answers. It ends when the VM is gone, so a test run that is cut off leaves nothing behind.
  """
  @spec hanging(String.t()) :: Path.t()
  def hanging(step \\ ":"),
    do: script("while kill -0 $PPID 2>/dev/null; do #{step}; done")

  @doc "An engine that gives the same answer to every question, in the right form."
  @spec answering(String.t()) :: Path.t()
  def answering(answer) do
    script("""
    while read -r line; do
      case "$line" in
        *check-sat*) echo "#{answer}" ;;
      esac
      case "$line" in
        *echo*) tag=${line#*\\"}; echo "\\"${tag%\\"*}\\"" ;;
      esac
    done
    """)
  end

  @doc """
  Is a process with this script in its command line still alive?

  A process that was killed can be visible for a moment longer, so this looks again for up to two seconds.
  """
  @spec running?(Path.t(), non_neg_integer()) :: boolean()
  def running?(path, attempts \\ 40) do
    cond do
      not String.contains?(processes(), path) ->
        false

      attempts == 0 ->
        true

      true ->
        Process.sleep(50)
        running?(path, attempts - 1)
    end
  end

  # The command lines of all processes. A small Linux image has no `ps`.
  defp processes do
    if File.exists?("/proc/self/cmdline") do
      for file <- Path.wildcard("/proc/[0-9]*/cmdline"),
          {:ok, line} <- [File.read(file)],
          into: "",
          do: line <> "\n"
    else
      "ps" |> System.cmd(["-A", "-o", "command"]) |> elem(0)
    end
  end
end
