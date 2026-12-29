defmodule Sequent.Test.GeneratedContracts do
  @moduledoc """
  Tries to find a mistake in what is concluded from `@requires` and `@spec`.

  Each function of `Sequent.Test.RandomCode.contracts/4` is asked about without any runs. Then it runs, in two versions: as it is
  written, and so that a call which breaks a `@requires` throws. Whatever goes wrong there may not have been excluded before.
  """

  # The modules are made here, so their names are new.
  # credo:disable-for-this-file Credo.Check.Warning.UnsafeToAtom

  alias Sequent.Peer
  alias Sequent.Program
  alias Sequent.Sweep
  alias Sequent.Test.Assumed
  alias Sequent.Test.RandomCode
  alias Sequent.Test.Versions

  @runs 300

  @typedoc "What came out for one claim about one function. `example` is a call for which it does not hold."
  @type result :: %{
          seed: integer(),
          claim: atom(),
          function: atom(),
          verdict: atom(),
          assumptions: [term()],
          example: map() | nil,
          wrong: boolean()
        }

  @doc "Writes `count` pairs of functions from each seed. A seed whose code cannot be compiled is left out."
  @spec run(Enumerable.t(integer()), pos_integer(), keyword()) :: [result()]
  def run(seeds, count, opts \\ []) do
    pairs =
      for seed <- seeds,
          written = compile(seed, count, []),
          checked = compile(seed, count, checked: true),
          do: {seed, written, checked}

    binaries = Enum.flat_map(pairs, fn {_, written, checked} -> [written, checked] end)
    {:ok, peer} = Peer.start([], new: binaries)

    try do
      program = Program.new(new: binaries)
      written = for {seed, _, _} <- pairs, do: name(seed, [])
      checked = for {seed, _, _} <- pairs, do: name(seed, checked: true)
      asked = answers(program, written, [runs: 0, peer: peer] ++ opts)
      tried = answers(program, written, [runs: @runs, peer: peer] ++ opts)
      strict = answers(program, checked, [runs: @runs, peer: peer] ++ opts)
      for {key, answer} <- asked, do: judged({program, peer}, {key, answer}, tried, strict)
    after
      Peer.stop(peer)
    end
  end

  defp answers(program, modules, opts) do
    functions = Sweep.functions(program, modules)
    {:ok, answers} = Sweep.run(program, functions, opts)

    for %{claim: {claim, {module, name, _}}} = answer <- answers,
        into: %{},
        do: {{seed(module), name, claim}, answer}
  end

  # A broken condition shows in the version that throws. What is returned after it shows in the other one.
  defp judged(where, {{seed, name, claim} = key, answer}, tried, strict) do
    example =
      if claim == :never_raises,
        do: example(strict[key]) || example(tried[key]),
        else: example(tried[key])

    %{
      seed: seed,
      claim: claim,
      function: name,
      verdict: answer.verdict,
      assumptions: answer.assumptions,
      example: example,
      wrong:
        example != nil and says?(claim, answer) and
          not excused?(where, seed, answer, {example, tried})
    }
  end

  defp example(%{example: example}), do: example
  defp example(nil), do: nil

  defp says?(:never_raises, answer), do: answer.verdict in [:proved, :proved_if]
  defp says?(_, answer), do: answer.verdict in [:proved, :proved_if, :proved_if_returns]

  # That a call returns is an assumption about what it does when it is allowed.
  defp excused?(
         {program, peer},
         seed,
         %{claim: {_, {module, name, _}}} = answer,
         {example, tried}
       ) do
    call = {module, name, example.arguments}

    Enum.any?(answer.assumptions, fn
      {:returns, function, _} -> Assumed.raises?(program, peer, function, call)
      {:spec, {_, name, _}} -> example(tried[{seed, name, :keeps_spec}]) != nil
      {:spec_for, {_, name, _}, _} -> example(tried[{seed, name, :keeps_spec}]) != nil
      _ -> false
    end)
  end

  @doc "The code of the pair to which a result belongs, with what it calls."
  @spec source(result(), pos_integer()) :: String.t()
  def source(%{seed: seed, function: function}, count) do
    [_, number] = function |> Atom.to_string() |> String.split("_")

    {:defmodule, _, [_, [do: {:__block__, _, parts}]]} =
      RandomCode.contracts(name(seed, []), seed, count)

    parts = Enum.map(parts, &Macro.to_string/1)
    at = Enum.find_index(parts, &(&1 =~ ~r/^@spec part_#{number}\(/)) - 1

    mine =
      parts
      |> Enum.drop(at)
      |> Enum.take_while(
        &(not (&1 =~ ~r/^(@spec|def) part_#{String.to_integer(number) + 1}\b|^defp help_/))
      )

    helpers =
      for "defp help_" <> _ = text <- parts,
          [name] = Regex.run(~r/help_\d+/, text),
          Enum.any?(mine, &(&1 =~ name <> "(")),
          do: text

    Enum.join(mine ++ helpers, "\n")
  end

  defp compile(seed, count, opts) do
    [binary] =
      seed
      |> name(opts)
      |> RandomCode.contracts(seed, count, opts)
      |> Macro.to_string()
      |> Versions.compile()

    binary
  rescue
    _ in [CompileError, FunctionClauseError] -> nil
  end

  defp name(seed, []), do: Module.concat(__MODULE__, "Seed#{seed}")
  defp name(seed, checked: true), do: Module.concat(__MODULE__, "Checked#{seed}")

  defp seed(module) do
    [number] = Regex.run(~r/\d+$/, Atom.to_string(module))
    String.to_integer(number)
  end
end
