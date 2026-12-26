defmodule Mix.Tasks.Sequent.Setup do
  @shortdoc "Downloads the prover and the proof checker"
  @moduledoc """
  Downloads the two programs that Sequent needs, checks their digests and stores them in your cache.

      $ mix sequent.setup

  The programs are cvc5, which finds proofs, and Ethos, which checks them. Together they take about
  25 MB of disk space. They are shared by all your projects, and a second run does nothing.

  Set `SEQUENT_CVC5` and `SEQUENT_ETHOS` to use copies that you manage yourself. They must be the same
  builds, because their digests are pinned.
  """

  use Mix.Task

  alias Sequent.Engine.Pinned
  alias Sequent.Engine.Setup

  @impl Mix.Task
  @spec run([String.t()]) :: :ok
  def run(_) do
    case Setup.run() do
      {:ok, outcomes} -> Enum.each(outcomes, &report/1)
      {:error, message} -> Mix.raise(message)
    end
  end

  defp report({program, outcome, path}) do
    word = if outcome == :installed, do: "installed", else: "already there"
    Mix.shell().info("#{program} #{Pinned.version(program)}  #{word}  #{path}")
  end
end
