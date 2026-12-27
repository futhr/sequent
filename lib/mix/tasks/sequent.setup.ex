defmodule Mix.Tasks.Sequent.Setup do
  @shortdoc "Downloads the prover and the proof checker"
  @moduledoc """
  Installs the pinned builds of cvc5 and Ethos and checks a small proof.

      $ mix sequent.setup

  cvc5 produces proofs and Ethos checks them. Projects share the downloads in your
  user cache. Set `SEQUENT_CACHE` to choose another directory.

  To use existing binaries, set `SEQUENT_CVC5` and `SEQUENT_ETHOS` to their paths.
  Sequent checks each executable against its expected digest, including cached copies.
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
