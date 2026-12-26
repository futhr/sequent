defmodule Sequent.Test.GeneratedRewrites do
  @moduledoc """
  Tries to find two versions of a function that are called the same and are not.

  The pipelines of `Sequent.Test.RandomRewrites` are compared without any runs. Then both versions run with the same random lists.
  """

  # The modules are made here, so their names are new.
  # credo:disable-for-this-file Credo.Check.Warning.UnsafeToAtom

  alias Sequent.Against
  alias Sequent.Against.Changes
  alias Sequent.Peer
  alias Sequent.Program
  alias Sequent.Test.RandomRewrites
  alias Sequent.Test.Versions

  @runs 400

  @typedoc "What came out for one function. `example` is a call for which the two versions differ."
  @type result :: %{
          seed: integer(),
          function: atom(),
          verdict: atom(),
          up_to: pos_integer() | nil,
          example: map() | nil,
          wrong: boolean()
        }

  @doc "Writes `count` functions from each seed, twice."
  @spec run(Enumerable.t(integer()), pos_integer(), keyword()) :: [result()]
  def run(seeds, count, opts \\ []) do
    sources = for seed <- seeds, do: RandomRewrites.modules(name(seed), seed, count)

    versions =
      for side <- [:old, :new], do: {side, Enum.flat_map(sources, &Versions.compile(&1[side]))}

    program = Program.new(versions)
    edited = Changes.list(program).edited
    {:ok, peer} = Peer.start([], [changed: Changes.modules(program)] ++ versions)

    try do
      {:ok, asked} = Against.run(program, edited, opts)
      {:ok, tried} = Against.run(program, edited, [runs: @runs, peer: peer] ++ opts)

      for {%{claim: claim} = answer, %{claim: claim} = tried} <- Enum.zip(asked, tried),
          do: judged(answer, tried.example)
    after
      Peer.stop(peer)
    end
  end

  defp judged(%{claim: {:same, {module, name, _}}} = answer, example) do
    %{
      seed: seed(module),
      function: name,
      verdict: answer.verdict,
      up_to: answer.up_to,
      example: example,
      wrong:
        example != nil and (answer.verdict in [:proved, :proved_if] or longer?(answer, example))
    }
  end

  # The remark about short lists is a claim too.
  defp longer?(%{up_to: nil}, _), do: false
  defp longer?(%{up_to: up_to}, %{arguments: [list, _]}), do: length(list) <= up_to

  @doc "The code of both versions of the function to which a result belongs."
  @spec source(result(), pos_integer()) :: String.t()
  def source(%{seed: seed, function: function}, count) do
    %{old: old, new: new} = seed |> name() |> RandomRewrites.modules(seed, count)

    for(
      code <- [old, new],
      line <- String.split(code, "\n"),
      line =~ ~r/(spec|def) #{function}\(/,
      do: line
    )
    |> Enum.uniq()
    |> Enum.join("\n")
  end

  defp name(seed), do: Module.concat(__MODULE__, "Seed#{seed}")

  defp seed(module) do
    [number] = Regex.run(~r/\d+$/, Atom.to_string(module))
    String.to_integer(number)
  end
end
