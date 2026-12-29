defmodule Sequent.Test.GeneratedLoops do
  @moduledoc """
  Tries to find a mistake in the proofs about functions that call themselves.

  Each law of `Sequent.Test.RandomCode.loops/3` goes through the whole prover twice, first without any runs and then with them.
  Nothing that a run breaks may be proved. If the proof rests on an assumption, that has to be wrong too.

  All of it runs in a `Sequent.Peer`. A loop like `[r | r]` makes values that no VM can compare, and random code finds them.
  """

  # The modules are made here, so their names are new.
  # credo:disable-for-this-file Credo.Check.Warning.UnsafeToAtom

  alias Sequent.Laws
  alias Sequent.Peer
  alias Sequent.Program
  alias Sequent.Sweep
  alias Sequent.Test.Assumed
  alias Sequent.Test.Generated
  alias Sequent.Test.RandomCode
  alias Sequent.Test.Versions
  alias Sequent.Twin

  @runs 300

  @typedoc """
  What came out for one law. `example` is a call that breaks it. `wrong` says that it was proved all the same, and `compiler` that it
  holds when the code is compiled without the optimiser.
  """
  @type result :: %{
          seed: integer(),
          law: atom(),
          verdict: atom(),
          assumptions: [term()],
          example: map() | nil,
          wrong: boolean(),
          compiler: boolean()
        }

  @doc "Writes `count` laws from each seed, and proves and runs all of them. A seed whose code cannot be compiled is left out."
  @spec run(Enumerable.t(integer()), pos_integer(), keyword()) :: [result()]
  def run(seeds, count, opts \\ []) do
    modules = for seed <- seeds, binary = compile(seed, count), do: {seed, binary}
    names = for {seed, _} <- modules, do: name(seed)

    with_peer(for({_, binary} <- modules, do: binary), fn program, peer ->
      goals = Laws.goals(program, names)
      {:ok, %{answers: proved}} = Laws.run(program, goals, [runs: 0, peer: peer] ++ opts)
      {:ok, %{answers: tried}} = Laws.run(program, goals, [runs: @runs, peer: peer] ++ opts)
      bodies = for [goal | _] <- goals, into: %{}, do: {goal.claim, elem(goal.body, 2)}
      judged({program, peer, bodies}, Enum.zip(proved, tried), count)
    end)
  end

  defp with_peer(binaries, fun) do
    {:ok, peer} = Peer.start([], new: binaries)

    try do
      fun.(Program.new(new: binaries), peer)
    after
      Peer.stop(peer)
    end
  end

  defp judged(where, answers, count) do
    for {answer, trial} <- answers do
      {:law, {module, law, _}} = answer.claim
      seed = seed(module)
      wrong? = trial.example != nil and proved?(answer) and not excused?(where, answer, trial)

      %{
        seed: seed,
        law: law,
        verdict: answer.verdict,
        assumptions: answer.assumptions,
        example: trial.example,
        wrong: wrong?,
        compiler: wrong? and holds_plainly?(seed, count, law)
      }
    end
  end

  @doc "The code of one law and its two functions, with what they call."
  @spec source(result(), pos_integer()) :: String.t()
  def source(%{seed: seed, law: law}, count) do
    "law_" <> number = Atom.to_string(law)
    {:defmodule, _, [_, [do: {:__block__, _, parts}]]} = RandomCode.loops(name(seed), seed, count)
    texts = Enum.map(parts, &Macro.to_string/1)
    mine = Enum.filter(texts, &(&1 =~ ~r/(one|other|law)_#{number}\b|(one|other)_#{number}_from/))
    helpers = Enum.filter(texts, &(&1 =~ ~r/^defp help_/))

    used =
      for helper <- helpers,
          [name] = Regex.run(~r/help_\d+/, helper),
          Enum.any?(mine, &(&1 =~ name <> "(")),
          do: helper

    Enum.join(mine ++ used, "\n\n")
  end

  defp compile(seed, count) do
    [binary] =
      seed |> name() |> RandomCode.loops(seed, count) |> Macro.to_string() |> Versions.compile()

    binary
  rescue
    _ in [CompileError, FunctionClauseError] -> nil
  end

  defp name(seed), do: Module.concat(__MODULE__, "Seed#{seed}")

  defp seed(module),
    do:
      module
      |> Module.split()
      |> List.last()
      |> String.trim_leading("Seed")
      |> String.to_integer()

  defp proved?(answer), do: answer.verdict in [:proved, :proved_if, :proved_if_returns]

  # An answer with an assumption says nothing if the assumption is wrong. Then a run breaks that one as well.
  defp excused?({program, peer, bodies} = where, %{claim: {_, {module, _, _}}} = answer, trial) do
    call = {Twin.of(program, module), bodies[answer.claim], trial.example.arguments}

    Enum.any?(answer.assumptions, fn
      {:returns, function, _} -> Assumed.raises?(program, peer, function, call)
      {:spec, function} -> breaks_spec?(where, function)
      {:spec_for, function, _} -> breaks_spec?(where, function)
      _ -> false
    end)
  end

  # The specs of Erlang and Elixir are taken as true.
  defp breaks_spec?({program, peer, _}, {module, name, arity}) do
    functions = if module in program.versions.new, do: [{:new, module, name, arity}], else: []
    {:ok, answers} = Sweep.run(program, functions, runs: @runs, peer: peer)
    Enum.any?(answers, &match?(%{claim: {:keeps_spec, _}, verdict: :refuted}, &1))
  end

  defp holds_plainly?(seed, count, law) do
    module = name(seed)
    binary = module |> RandomCode.loops(seed, count) |> Generated.compile_plainly()

    with_peer([binary], fn program, peer ->
      goals =
        for [goal | _] = goals <- Laws.goals(program, [module]),
            match?({:law, {_, ^law, _}}, goal.claim),
            do: goals

      {:ok, %{answers: [answer]}} = Laws.run(program, goals, runs: @runs, peer: peer)
      answer.example == nil
    end)
  end
end
