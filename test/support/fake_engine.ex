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

  @doc "Is a process with this script in its command line still alive?"
  @spec running?(Path.t()) :: boolean()
  def running?(path) do
    {output, _} = System.cmd("ps", ["-A", "-o", "command"])
    String.contains?(output, path)
  end
end
