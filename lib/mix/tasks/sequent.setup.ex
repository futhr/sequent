defmodule Mix.Tasks.Sequent.Setup do
  @shortdoc "Downloads the prover and the proof checker"
  @moduledoc """
  Downloads the two programs that Sequent needs, checks their digests and stores them in your cache.

      $ mix sequent.setup

  The programs are cvc5, which finds proofs, and Ethos, which checks them. Together they take about
  25 MB of disk space. They are shared by all your projects. At the end both answer a small question, to see that they run on
  this machine. A second run does only that.

  Set `SEQUENT_CVC5` and `SEQUENT_ETHOS` to use copies that you manage yourself. They must be the same
  builds, because their digests are pinned.
  """

  use Mix.Task

  alias Sequent.Engine.Pinned
  alias Sequent.Engine.Setup

  @impl Mix.Task
  @spec run([String.t()]) :: :ok
  def run(_) do
    with {:ok, outcomes} <- Setup.run(),
         :ok <- Enum.each(outcomes, &report/1),
         :ok <- Setup.try_out() do
      Mix.shell().info("Both work.")
    else
      {:error, message} -> Mix.raise(message)
    end
  end

  defp report({program, outcome, path}) do
    word = if outcome == :installed, do: "installed", else: "already there"
    Mix.shell().info("#{program} #{Pinned.version(program)}  #{word}  #{path}")
  end
end
