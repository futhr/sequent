defmodule Sequent.Test.GeneratedPipelines do
  @moduledoc """
  Tries to find a mistake in what is said about library functions that go through a list.

  Each function of `Sequent.Test.RandomPipelines` is asked about without any runs. Then it runs with random lists.
  """

  # The modules are made here, so their names are new.
  # credo:disable-for-this-file Credo.Check.Warning.UnsafeToAtom

  alias Sequent.Peer
  alias Sequent.Program
  alias Sequent.Sweep
  alias Sequent.Test.Assumed
  alias Sequent.Test.RandomPipelines
  alias Sequent.Test.Versions

  @runs 400

  @typedoc "What came out for one claim about one function. `example` is a call for which it does not hold."
  @type result :: %{
          seed: integer(),
          claim: atom(),
          function: atom(),
          verdict: atom(),
          kind: atom(),
          assumptions: [term()],
          example: map() | nil,
          wrong: boolean()
        }

  @doc "Writes `count` functions from each seed."
  @spec run(Enumerable.t(integer()), pos_integer(), keyword()) :: [result()]
  def run(seeds, count, opts \\ []) do
    binaries =
      Enum.flat_map(
        seeds,
        &(&1 |> name() |> RandomPipelines.module(&1, count) |> Versions.compile())
      )

    {:ok, peer} = Peer.start([], new: binaries)

    try do
      program = Program.new(new: binaries)
      functions = Sweep.functions(program, Enum.map(seeds, &name/1))
      {:ok, asked} = Sweep.run(program, functions, [runs: 0, peer: peer] ++ opts)
      {:ok, tried} = Sweep.run(program, functions, [runs: @runs, peer: peer] ++ opts)

      examples =
        for %{example: example, claim: claim} when example != nil <- tried,
            into: %{},
            do: {claim, example}

      Enum.map(asked, &judged({program, peer}, &1, examples[&1.claim]))
    after
      Peer.stop(peer)
    end
  end

  defp judged(where, %{claim: {claim, {module, name, _}}} = answer, example) do
    %{
      seed: seed(module),
      claim: claim,
      function: name,
      verdict: answer.verdict,
      kind: answer.kind,
      assumptions: answer.assumptions,
      example: example,
      wrong: example != nil and says?(claim, answer) and not excused?(where, answer, example)
    }
  end

  defp says?(:never_raises, answer), do: answer.verdict in [:proved, :proved_if]
  defp says?(_, answer), do: answer.verdict in [:proved, :proved_if, :proved_if_returns]

  # An answer can take for granted that some call returns.
  defp excused?({program, peer}, %{claim: {_, {module, name, _}}} = answer, example) do
    call = {module, name, example.arguments}

    Enum.any?(answer.assumptions, fn
      {:returns, function, _} -> Assumed.raises?(program, peer, function, call)
      _ -> false
    end)
  end

  @doc "The code of the function to which a result belongs."
  @spec source(result(), pos_integer()) :: String.t()
  def source(%{seed: seed, function: function}, count) do
    seed
    |> name()
    |> RandomPipelines.module(seed, count)
    |> String.split("\n")
    |> Enum.filter(&(&1 =~ ~r/(spec|def) #{function}\(/))
    |> Enum.join("\n")
  end

  defp name(seed), do: Module.concat(__MODULE__, "Seed#{seed}")

  defp seed(module) do
    [number] = Regex.run(~r/\d+$/, Atom.to_string(module))
    String.to_integer(number)
  end
end
