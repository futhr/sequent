defmodule Sequent.Against do
  @moduledoc """
  Compares two versions of a program, function by function.

  Each edited function is read twice, once from each version, for the same unknown arguments. The claim is that both
  give the same value and ask the outside world the same things in the same order, or that both do not return.

  While one function is compared, calls to other edited functions are taken to behave the same in both versions. An
  answer that needed this counts only if those functions are proved too. This is sound by induction on how
  deep the calls go, and says nothing about a loop that no longer ends.

  A function is tried in several ways, the most general first. See `ways/0`.
  """

  alias Sequent.Against.Callers
  alias Sequent.Against.Comparison
  alias Sequent.Against.Helpers
  alias Sequent.Against.IndirectCalls
  alias Sequent.Against.Loops
  alias Sequent.Against.Trials
  alias Sequent.Answer
  alias Sequent.Calls
  alias Sequent.Claim
  alias Sequent.Engine
  alias Sequent.Engine.Session
  alias Sequent.Identity
  alias Sequent.Program
  alias Sequent.Specs
  alias Sequent.Sweep

  # The second one reads every edited function in place. It leans on nothing, and has to come before the limit is used up.
  @ways (for inputs <- [:any, :spec],
             {assume, trust_specs, read_packages} <- [
               {:edited, false, false},
               {:itself, false, true},
               {:edited, false, true},
               {:edited, true, true},
               {:itself, true, true}
             ] do
           %{
             inputs: inputs,
             assume: assume,
             trust_specs: trust_specs,
             read_packages: read_packages
           }
         end)

  # So many inputs from the engine are tried for each open function.
  @most_tries 3

  # So many helpers are read in place, one at a time.
  @most_helpers 4

  @doc """
  The ways in which a function is tried, in order. `try_ways/4` adds some after those that assume the most: each reads
  one unedited helper that the function calls.
  """
  @spec ways() :: [Comparison.way()]
  def ways, do: @ways

  @doc """
  Compares edited functions. Every answer has the claim `{:same, function}`, and `detail` says for which inputs it holds.

  | Verdict | Meaning |
  |---------|---------|
  | `:proved` | same |
  | `:proved_if` | same, if the listed functions keep their `@spec`s or behave the same |
  | `:refuted` | different, with an example |
  | `:unknown` | open |

  For a private function `detail` can be `%{inputs: :callers}`. It is not the same for every input, or was not shown to
  be, but all functions that call it behave as before.

  With `:peer`, a running `Sequent.Peer`, both versions are run first. Without it no function is run, and nothing is
  ever `:refuted`. Other options: `:runs`, how often each function is run, 400 by default; and those of
  `Sequent.Engine.map/3`.
  """
  @spec run(Program.t(), [mfa()], keyword()) :: {:ok, [Answer.t()]} | {:error, term()}
  def run(program, edited, opts \\ []) do
    Identity.index(program)
    trials = Trials.run(program, edited, opts)

    different =
      for {function, %{example: %{}} = trial} <- trials, do: different(program, function, trial)

    rest = edited -- Enum.map(different, &elem(&1.claim, 1))

    with {:ok, aliases} <- Helpers.replaced(program, rest, opts),
         :ok <- if(aliases == %{}, do: :ok, else: Identity.index(program, aliases)),
         {:ok, first} <- each(rest, opts, &try_ways(program, &1, @ways, &2)),
         {:ok, second} <- again(program, first, opts),
         {:ok, second} <- by_induction(program, second, opts),
         {:ok, second} <- calculated(program, second, opts),
         {:ok, %{kept: kept}} <- settle_specs(program, second, opts) do
      answers = finish(program, second, kept)
      runs = Map.new(trials, fn {function, trial} -> {function, trial.runs} end)
      counted = Enum.map(answers, &%{&1 | runs: runs[elem(&1.claim, 1)]})

      with {:ok, answers} <- by_callers(program, different ++ counted, opts),
           do: {:ok, Enum.map(answers, &%{Claim.finished(&1, &1) | trouble: nil})}
    end
  end

  # A loop that was written in another way. The edited places by themselves are less to look at than the whole function.
  defp by_induction(program, answers, opts) do
    {open, done} = Enum.split_with(answers, &(&1.verdict == :unknown))

    with {:ok, tried} <-
           each(open, opts, fn %{claim: {:same, function}} = answer, session ->
             {found, session} = Loops.by_pieces(program, function, Session.forgive(session))

             {found, session} =
               if found == nil and Loops.rewritten?(program, function),
                 do: Loops.compare(program, function, session),
                 else: {found, session}

             {if(found, do: %{found | time: answer.time}, else: answer), session}
           end) do
      {:ok, Enum.sort_by(done ++ tried, & &1.claim)}
    end
  end

  # What can still be said about functions that stay open. The engine often knows arguments with which the two versions could differ.
  # Whether they do is seen by running both. If they do not, they may at least be the same for short lists.
  defp calculated(program, answers, opts) do
    open = for %{verdict: :unknown, claim: {:same, function}} <- answers, do: function
    peer = if Keyword.get(opts, :runs, 1) > 0, do: opts[:peer]
    run? = fn function -> peer != nil and Trials.harmless?(program, function) end

    ask = fn function, session ->
      session = session |> Session.forgive() |> Session.calm()
      {short, session} = short(program, function, session)

      if run?.(function) and short.inputs == [] do
        types = Trials.types(program, function)
        {inputs, session} = Comparison.candidates(program, function, types, session, @most_tries)
        {%{short | inputs: inputs}, session}
      else
        {short, session}
      end
    end

    with {:ok, found} <- Engine.map(open, opts, ask) do
      found = open |> Enum.zip(found) |> Map.new()
      inputs = for function <- open, run?.(function), do: {function, found[function].inputs}
      trials = Trials.again(program, peer, inputs)
      {:ok, Enum.map(answers, &with_hints(program, &1, found, trials))}
    end
  end

  defp short(program, function, session) do
    if Loops.rewritten?(program, function) and IndirectCalls.changed(program, function) == [],
      do: Loops.short(program, function, session),
      else: {%{up_to: nil, inputs: []}, session}
  end

  defp with_hints(program, %{claim: {:same, function}} = answer, found, trials) do
    case {trials, found} do
      {%{^function => %{example: %{}} = trial}, _} -> different(program, function, trial)
      {_, %{^function => %{up_to: up_to}}} -> %{answer | up_to: up_to}
      _ -> answer
    end
  end

  # What a private function does for inputs that no caller gives it is of no interest to anybody.
  defp by_callers(program, answers, opts) do
    {good, rest} = Enum.split_with(answers, &same_for_every_input?/1)
    same = MapSet.new(good, &elem(&1.claim, 1))

    with {:ok, found} <- Callers.check(program, Enum.map(rest, &elem(&1.claim, 1)), same, opts) do
      judged = Enum.map(rest, &judge(&1, found))
      {:ok, program |> finish(good ++ judged, MapSet.new()) |> Enum.sort_by(& &1.claim)}
    end
  end

  defp judge(%{claim: {_, function}} = answer, found) do
    cond do
      proof = found.same[function] -> %{proof | runs: answer.runs, time: answer.time}
      function in found.cleared -> cleared(answer)
      true -> answer
    end
  end

  defp cleared(answer),
    do: %{
      answer
      | verdict: :proved,
        kind: nil,
        unknowns: [],
        assumptions: [],
        example: nil,
        detail: %{inputs: :callers}
    }

  defp same_for_every_input?(answer),
    do: match?(%{verdict: :proved, assumptions: [], detail: %{inputs: :any}}, answer)

  defp different(program, function, trial) do
    %{
      Comparison.base(program, function)
      | verdict: :refuted,
        example: trial.example,
        runs: trial.runs
    }
  end

  # -- Trying to prove it ------------------------------------------------------------------------

  defp each(functions, opts, fun) do
    Engine.map(functions, opts, fn function, session ->
      started = System.monotonic_time(:millisecond)
      session = Session.calm(session)
      {answer, session} = fun.(function, session)
      time = System.monotonic_time(:millisecond) - started
      # What an earlier step noted counts too.
      noted = if answer.trouble, do: Session.note(session, answer.trouble), else: session
      {%{answer | time: answer.time + time, trouble: noted.trouble}, session}
    end)
  end

  # The first way that gives a proof. Without one, the first answer that had read all code but the edited functions says best what is
  # missing.
  defp try_ways(program, function, ways, session) do
    ways =
      ways
      |> Enum.reject(&(&1.inputs == :spec and not Specs.in_both?(program, function)))
      |> with_helpers(program, function)

    {_, answer, session} =
      Enum.reduce_while(ways, {false, nil, Session.forgive(session)}, fn way,
                                                                         {read?, first, session} ->
        {answer, session} = Comparison.compare(program, function, way, session)
        first = if read?, do: first, else: answer
        read? = read? or (way.read_packages and way.assume == :edited)

        cond do
          answer.verdict in [:proved, :proved_if] -> {:halt, {read?, answer, session}}
          Comparison.given_up?(session) -> {:halt, {read?, first, session}}
          true -> {:cont, {read?, first, session}}
        end
      end)

    {answer, session}
  end

  # A helper that is a mere name in both versions can be what makes them equal, as in `scale(x, 0)` and `x`. Reading all
  # helpers at once makes the question too large, so this reads one.
  defp with_helpers(ways, program, function) do
    {most, rest} = Enum.split_while(ways, &(&1.inputs == :any and not last_for_any?(&1)))
    assumes? = Enum.any?(most, &(&1.assume == :edited))

    one_read =
      for helper <- if(assumes?, do: helpers(program, function), else: []),
          do: %{
            inputs: :any,
            assume: {:except, MapSet.new([helper])},
            trust_specs: false,
            read_packages: true
          }

    most ++ one_read ++ rest
  end

  defp last_for_any?(way), do: way.assume == :itself and way.trust_specs

  defp helpers(program, {module, name, arity} = function) do
    [new, old] =
      for side <- [:new, :old], do: Calls.of(program, {side, module, name, arity}) || []

    # One that is called in one version only is the most likely to explain the difference.
    ((new -- old) ++ (old -- new) ++ new)
    |> Enum.uniq()
    |> Enum.filter(&(is_tuple(&1) and &1 != function and shared?(program, &1)))
    |> Enum.take(@most_helpers)
  end

  defp shared?(program, {module, name, arity}) do
    Program.two_versions?(program, module) and
      Enum.all?([:new, :old], &Program.defined?(program, {&1, module, name, arity})) and
      Identity.shared?(program, Identity.of(program, {:new, module, name, arity}))
  end

  # An answer can lean on a function that turned out to be open. Then it is tried without that help.
  defp again(program, answers, opts) do
    same = same(answers)
    {weak, good} = Enum.split_with(answers, &leans_on_open?(&1, same))
    ways = Enum.filter(@ways, &(&1.assume == :itself))

    with {:ok, retried} <-
           each(weak, opts, fn answer, session ->
             {_, function} = answer.claim
             {strict, session} = try_ways(program, function, ways, session)
             better? = strict.verdict in [:proved, :proved_if]
             {if(better?, do: %{strict | time: answer.time}, else: answer), session}
           end) do
      {:ok, Enum.sort_by(good ++ retried, & &1.claim)}
    end
  end

  defp leans_on_open?(answer, same) do
    Enum.any?(answer.assumptions, fn
      {:same, function} -> not MapSet.member?(same, function)
      _ -> false
    end)
  end

  # The largest set of functions that are the same for every input when the others in it are.
  defp same(answers) do
    candidates =
      for %{verdict: verdict, detail: %{inputs: :any}} = answer
          when verdict in [:proved, :proved_if] <- answers,
          into: %{},
          do: {elem(answer.claim, 1), for({:same, function} <- answer.assumptions, do: function)}

    closed(candidates)
  end

  defp closed(candidates) do
    supported =
      Map.filter(candidates, fn {_, needs} -> Enum.all?(needs, &is_map_key(candidates, &1)) end)

    if map_size(supported) == map_size(candidates),
      do: candidates |> Map.keys() |> MapSet.new(),
      else: closed(supported)
  end

  # A `@spec` that was believed has to hold in both versions.
  defp settle_specs(program, answers, opts) do
    needed =
      for function <- Specs.needed(answers),
          side <- [:new, :old],
          do: Specs.on_side(program, side, function)

    Specs.settle(
      program,
      needed,
      %{},
      &Sweep.keep_specs(program, &1, Keyword.put(opts, :runs, 0))
    )
  end

  # An answer is free of conditions only if those that it leans on are.
  defp finish(program, answers, kept) do
    spec_kept? = fn function ->
      Enum.all?([:new, :old], &(Specs.on_side(program, &1, function) in kept))
    end

    answers =
      Enum.map(
        answers,
        &Specs.drop(&1, fn assumption ->
          match?({:spec, _}, assumption) and spec_kept?.(elem(assumption, 1))
        end)
      )

    free =
      Enum.filter(answers, fn answer -> Enum.all?(answer.assumptions, &match?({:same, _}, &1)) end)

    same = same(free)

    Enum.map(
      answers,
      &Specs.drop(&1, fn assumption ->
        match?({:same, _}, assumption) and elem(assumption, 1) in same
      end)
    )
  end
end
