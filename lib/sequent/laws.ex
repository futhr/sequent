defmodule Sequent.Laws do
  @moduledoc """
  Checks laws and postconditions declared with `use Sequent`.

  A proof may lean on two things about functions of the project: that they keep their `@spec`, and that they return. Both
  are settled afterwards, by `Sequent.Specs` and `Sequent.Termination`. What cannot be settled is named in the answer.
  """

  alias Sequent.Answer
  alias Sequent.Cache.Counterexamples
  alias Sequent.Claim
  alias Sequent.Contract
  alias Sequent.Engine
  alias Sequent.Engine.Session
  alias Sequent.Facts
  alias Sequent.Goal
  alias Sequent.Induction
  alias Sequent.Program
  alias Sequent.Purity
  alias Sequent.Purity.Passed
  alias Sequent.Short
  alias Sequent.Specs
  alias Sequent.State
  alias Sequent.Sweep
  alias Sequent.Termination
  alias Sequent.Trial
  alias Sequent.Twin

  @doc "The claims that are written in some modules, in their order."
  @spec goals(Program.t(), [module()]) :: [[Goal.t()]]
  def goals(program, modules) do
    for module <- modules,
        %{kind: kind} = contract <- Contract.all(program, module),
        kind in [:law, :ensures],
        do: Goal.all(program, contract)
  end

  @doc """
  Answers each claim. A claim about a function with several clauses in its `@spec` is a list of goals, one for each, and
  gets one answer.

  Each claim is first tried with random arguments, and one that stays open also with arguments from the engine. A failure that
  is found this way is real. `ensured` are the functions that
  keep all of their `@ensures`, without any assumption. Other checks can build on those.

  Options: `:runs`, how often each claim is tried; `:peer`, a `Sequent.Peer` in which that is done; `:on_answer`, a function
  that is called with each answer; `:helping`, more claims to prove, about which there is no answer; and those of
  `Sequent.Engine.map/3`.
  """
  @spec run(Program.t(), [[Goal.t()]], keyword()) ::
          {:ok, %{answers: [Answer.t()], ensured: MapSet.t(Program.function_id())}}
          | {:error, term()}
  def run(program, claims, opts \\ []) do
    report = Keyword.get(opts, :on_answer, fn _ -> :ok end)
    all = with_used(program, claims) ++ Keyword.get(opts, :helping, [])

    with {:ok, found} <- first_look(program, all, opts),
         {:ok, found} <- with_ensures(program, found, opts),
         {:ok, settled} <- settle(program, found, opts),
         {:ok, found} <- without_doubts(program, found, settled, opts),
         {:ok, found} <- with_ensures(program, found, opts),
         {:ok, settled} <- settle(program, found, opts) do
      answers = found |> Enum.take(length(claims)) |> Enum.map(&answer(program, &1, settled))
      Enum.each(answers, report)
      {:ok, %{answers: answers, ensured: settled.ensures}}
    end
  end

  # -- One claim ---------------------------------------------------------------------------------

  # What is known about a claim: its goals, what came out for each, and how often it was tried.
  defp first_look(program, claims, opts) do
    Twin.prepare(program, for([goal | _] <- claims, do: goal.module), opts[:peer])

    in_order(claims, & &1, opts, fn goals, found, session ->
      {{tried, runs, trials}, session} =
        try_out(program, goals, Session.calm(session), opts)

      {results, session} =
        cond do
          tried != nil ->
            {[tried], session}

          effect = effect(program, hd(goals)) ->
            {[{:unsupported, effect}], session}

          trusted?(program, hd(goals)) ->
            {[:trusted], session}

          true ->
            prove(
              program,
              goals,
              [peer: opts[:peer], facts: given(program, goals, found)],
              session
            )
        end

      {results, hints, session} = try_again(program, {goals, results}, trials, session)
      {results, session} = with_result(program, goals, {results, runs}, session)

      for {:refuted, example} <- results,
          do: Counterexamples.keep(session.store, hd(goals).claim, example)

      claim = %{goals: goals, results: results, runs: runs, trouble: session.trouble}
      {Map.merge(hints, claim), session}
    end)
  end

  # -- Laws that use other laws ------------------------------------------------------------------

  # Adds the laws that some claims use and that nobody asked about.
  defp with_used(program, claims) do
    there = for [%{claim: claim} | _] <- claims, do: claim

    missing =
      for [%{uses: [_ | _] = uses, module: module} | _] <- claims,
          [%{claim: {:law, {_, name, _}} = claim} | _] = law <- goals(program, [module]),
          name in uses and claim not in there,
          uniq: true,
          do: law

    if missing == [], do: claims, else: with_used(program, claims ++ missing)
  end

  # Goes through claims so that a law comes after those that it uses. Those that do not wait for each other run at the same
  # time. `fun` also gets what came out for the claims before. The results are in the order of the claims.
  defp in_order(items, goals, opts, fun), do: in_order(items, goals, opts, fun, %{})

  defp in_order(items, goals, opts, fun, found) do
    waiting = Enum.reject(items, &is_map_key(found, name(goals.(&1))))
    names = MapSet.new(waiting, &name(goals.(&1)))

    ready =
      Enum.reject(waiting, fn item ->
        [%{uses: uses, module: module} | _] = goals.(item)
        Enum.any?(names, &(match?({{:law, {^module, _, _}}, _}, &1) and law_name(&1) in uses))
      end)

    if waiting == [] do
      {:ok, Enum.map(items, &Map.fetch!(found, name(goals.(&1))))}
    else
      with {:ok, results} <- Engine.map(ready, opts, &fun.(&1, found, &2)) do
        more = ready |> Enum.map(&name(goals.(&1))) |> Enum.zip(results) |> Map.new()
        in_order(items, goals, opts, fun, Map.merge(found, more))
      end
    end
  end

  # A function can have several `@ensures`, so what is claimed about it is not enough.
  defp name([%{claim: claim, body: body} | _]), do: {claim, body}
  defp law_name({{:law, {_, name, _}}, _}), do: name

  # The laws that a claim names, as facts.
  defp given(program, [%{uses: uses, module: module} | _], found) do
    for {{{:law, {^module, name, _}}, _}, %{goals: [goal], results: [result]}} <-
          Enum.sort_by(found, &elem(&1, 0)),
        name in uses,
        {:ok, fact} <- [Facts.law(program, goal, if(proved?(result), do: elem(result, 2)))],
        do: fact
  end

  # A condition on a result says nothing when there never is one.
  defp with_result(program, goals, {results, %{tried: tried, returned: 0}}, session)
       when tried > 0 do
    goals
    |> Enum.zip(results)
    |> Enum.map_reduce(session, fn
      {goal, {:open, _} = open}, session ->
        {never?, session} = Induction.never_returns?(program, goal, session)
        {if(never?, do: :never_returns, else: open), session}

      {_, result}, session ->
        {result, session}
    end)
  end

  defp with_result(_, _, {results, _}, session), do: {results, session}

  defp wrong_example(_, %{function: nil}, _), do: nil

  defp wrong_example(program, %{function: function}, opts) do
    if Keyword.get(opts, :runs, Trial.default_runs()) > 0 do
      case Trial.examples(program, function, opts[:peer]) do
        %{refused: []} -> nil
        %{refused: lines} -> {:wrong_example, lines}
      end
    end
  end

  # What came out at once, how many calls were made, and what is needed to try more, by goal.
  defp try_out(program, goals, session, opts) do
    if wrong = wrong_example(program, hd(goals), opts) do
      {{wrong, nil, %{}}, session}
    else
      trials =
        for goal <- goals,
            trial =
              Trial.goal(
                program,
                goal,
                Keyword.get(opts, :runs, Trial.default_runs()),
                opts[:peer]
              ),
            do:
              {goal,
               Trial.first(program, trial, Counterexamples.inputs(session.store, [goal.claim]))}

      {trials, session} = enough(program, trials, session)
      counts = for {_, trial} <- trials, do: Trial.counts(trial)

      tried =
        Enum.find_value(trials, fn {goal, trial} -> broken(program, goal, trial) end) ||
          if(counts != [] and Enum.all?(counts, &(&1.tried == 0)), do: :empty)

      {{tried, if(counts != [], do: sum(counts)), Map.new(trials)}, session}
    end
  end

  # When few random arguments pass the conditions, the engine is asked for some that do.
  defp enough(program, trials, session) do
    Enum.map_reduce(trials, session, fn {goal, trial}, session ->
      find = &Induction.candidates(program, goal, &2, :allowed, &1)
      {trial, session} = Trial.enough(program, trial, session, find)
      {{goal, trial}, session}
    end)
  end

  defp broken(program, goal, trial) do
    example = Trial.example(program, trial, &Trial.broken?(&1, goal))
    example && {:refuted, example}
  end

  # The engine often knows values with which an open claim could fail. Whether it does is seen by running the code.
  defp try_again(program, {goals, results}, trials, session) do
    {tried, session} =
      goals
      |> Enum.zip(results)
      |> Enum.map_reduce(session, fn
        {goal, {:open, _}}, session ->
          {short, session} = Short.look(program, goal, session)

          {inputs, session} =
            if is_map_key(trials, goal) and short.inputs == [],
              do: Induction.candidates(program, goal, session, :failing, 1),
              else: {short.inputs, session}

          {{confirmed(program, goal, trials[goal], inputs), short.up_to}, session}

        _, session ->
          {{nil, :all}, session}
      end)

    {tried, lengths} = Enum.unzip(tried)

    results =
      Enum.find_value(tried, results, fn tried ->
        match?({:failed, _}, tried) && [{:refuted, elem(tried, 1)}]
      end)

    # An atom is larger than any number.
    shortest = if nil in lengths, do: :all, else: Enum.min(lengths, fn -> :all end)

    hints = %{
      stuck_at: Enum.find_value(tried, &(match?({:passed, _}, &1) && elem(&1, 1))),
      up_to: if(shortest != :all, do: shortest)
    }

    {results, hints, session}
  end

  defp confirmed(_, _, nil, _), do: nil

  defp confirmed(program, goal, trial, inputs),
    do: Trial.confirm(program, trial, inputs, &Trial.broken?(&1, goal))

  defp sum(counts), do: Enum.reduce(counts, &Map.merge(&1, &2, fn _, a, b -> a + b end))

  # A contract is an expression that is read, and never a part of the program. So it may not do anything.
  defp effect(program, goal) do
    Enum.find_value([goal.body | goal.requires], fn function ->
      if not Purity.taken_as_pure?(program, function) and
           not Purity.touches_nothing?(program, function) and
           Passed.positions(program, function) == nil,
         do: Purity.blame(program, function)
    end)
  end

  defp trusted?(_, %{function: nil}), do: false
  defp trusted?(program, goal), do: Contract.of(program, goal.function, :trusted) != []

  defp prove(program, goals, settings, session) do
    Enum.map_reduce(goals, Session.forgive(session), &Facts.prove(program, &1, &2, settings))
  end

  # -- What the proofs lean on -------------------------------------------------------------------

  # Adds the claims of functions that a proof leans on and that nobody asked about.
  defp with_ensures(program, found, opts) do
    there = for %{goals: [goal | _]} <- found, uniq: true, do: goal.function
    needed = found |> states() |> Enum.flat_map(&leans(&1).ensures) |> Enum.uniq()

    case needed -- there do
      [] ->
        {:ok, found}

      missing ->
        claims =
          for function <- missing,
              contract <- Contract.of(program, function, :ensures),
              do: Goal.all(program, contract)

        with {:ok, more} <- first_look(program, claims, opts),
             do: with_ensures(program, found ++ more, opts)
    end
  end

  defp states(found),
    do: for(%{results: results} <- found, {:proved, _, state} <- results, do: state)

  # What a proof takes for granted.
  defp leans(state) do
    %{
      specs: state.trusted,
      ends: state.ends,
      ensures: state.equations.ensured,
      laws: state.equations.laws
    }
  end

  # A proof may have used something that turned out not to hold. Often there is another one that does not need it.
  defp without_doubts(program, found, settled, opts) do
    in_order(found, & &1.goals, opts, fn before, better, session ->
      case Enum.flat_map(before.results, &doubts(&1, settled)) do
        [] ->
          {before, session}

        doubts ->
          facts = given(program, before.goals, better)
          settings = [{:peer, opts[:peer]}, {:facts, facts} | distrusted(doubts)]
          {results, session} = prove(program, before.goals, settings, session)

          {if(Enum.all?(results, &proved?/1), do: %{before | results: results}, else: before),
           session}
      end
    end)
  end

  defp doubts({:proved, _, state}, settled) do
    for {kind, function} <- state |> leans() |> flat(),
        function not in settled[kind],
        do: {kind, function}
  end

  defp doubts(_, _), do: []

  defp distrusted(doubts) do
    [
      distrusted_specs: Keyword.get_values(doubts, :specs),
      distrusted_ends: Keyword.get_values(doubts, :ends),
      distrusted_ensures: Keyword.get_values(doubts, :ensures)
    ]
  end

  defp proved?(result), do: match?({:proved, _, _}, result)

  # What the proofs lean on, as far as it holds.
  defp settle(program, found, opts) do
    leans = found |> states() |> Enum.map(&leans/1)
    ends = Enum.flat_map(leans, &Enum.to_list(&1.ends))

    with {:ok, needs} <- Termination.collect(program, ends, opts),
         specs =
           Enum.flat_map(leans, &Enum.to_list(&1.specs)) ++
             Enum.flat_map(needs, &elem(&1, 1).specs),
         keep = &Sweep.keep_specs(program, &1, opts),
         {:ok, %{kept: kept, refuted: refuted, models: models}} <-
           Specs.settle(program, specs, %{}, keep) do
      settled = %{
        refuted: MapSet.union(MapSet.new(refuted, &Specs.assumption/1), refuted_claims(found)),
        # What rests on a model is not beyond doubt, so it stays among the things that the answer names.
        specs: MapSet.reject(kept, &is_map_key(models, &1)),
        ends:
          for(
            function <- Termination.settle(needs, kept),
            Termination.models(needs, function, models) == [],
            into: MapSet.new(),
            do: function
          ),
        laws: [],
        ensures: MapSet.new()
      }

      {:ok, %{settled | ensures: MapSet.new(ensures(found, settled))}}
    end
  end

  defp refuted_claims(found) do
    for %{goals: [%{claim: claim} | _], results: results} <- found,
        Enum.any?(results, &match?({:refuted, _}, &1)),
        into: MapSet.new(),
        do: claim
  end

  # The functions that keep all of their `@ensures`. As with endings, this starts with those that need no other one and
  # goes up from there. Two functions that lean on each other never count.
  defp ensures(found, settled) do
    needs =
      for {function, claims} <- Enum.group_by(found, &hd(&1.goals).function),
          function != nil,
          results = Enum.flat_map(claims, & &1.results),
          Enum.all?(results, &sound?(&1, settled)),
          into: %{} do
        ensures = Enum.flat_map(results, fn {:proved, _, state} -> leans(state).ensures end)
        {function, %{ends: ensures, specs: []}}
      end

    Termination.settle(needs, MapSet.new())
  end

  # Is there nothing in doubt but what other functions ensure?
  defp sound?({:proved, _, state} = result, settled) do
    MapSet.size(state.walks) == 0 and
      Enum.all?(doubts(result, settled), &match?({:ensures, _}, &1))
  end

  defp sound?(_, _), do: false

  # -- The answer --------------------------------------------------------------------------------

  defp answer(program, %{goals: [goal | _], results: results} = found, settled) do
    answer = %Answer{
      claim: goal.claim,
      verdict: :unknown,
      kind: :open,
      file: goal.file,
      line: goal.line,
      about: %{text: goal.text, names: goal.names},
      runs: found.runs
    }

    cond do
      Enum.all?(results, &proved?/1) ->
        assumptions = results |> Enum.flat_map(&left(&1, settled)) |> Enum.uniq() |> Enum.sort()
        verdict = if assumptions == [], do: :proved, else: :proved_if
        all = for {:proved, _, state} <- results, lean <- leans(state) |> flat(), do: lean
        leans_on = all |> Enum.map(&assumption/1) |> Enum.uniq() |> Enum.sort()

        answer =
          case results do
            [{:proved, {:tactic, mod}, _}] -> put_in(answer.about[:tactic], mod)
            _ -> answer
          end

        Specs.without_refuted(
          %{
            answer
            | verdict: verdict,
              kind: nil,
              assumptions: assumptions,
              leans_on: leans_on -- assumptions
          },
          &(&1 in settled.refuted)
        )

      :empty in results ->
        %{answer | kind: :empty_requires}

      :never_returns in results ->
        %{answer | kind: :never_returns}

      true ->
        results
        |> Enum.find(&(not proved?(&1)))
        |> other(%{answer | stuck_at: found.stuck_at, up_to: found.up_to})
        |> with_not_used(program, goal)
        |> Claim.finished(found)
    end
  end

  # Whoever names a law expects that it helps.
  defp with_not_used(%{kind: :open} = answer, program, %{uses: [_ | _] = uses} = goal) do
    not_used =
      for [%{claim: {:law, {_, name, _}}} = law] <- goals(program, [goal.module]),
          name in uses,
          Facts.law(program, law, nil) == :error,
          do: name

    if not_used == [], do: answer, else: %{answer | detail: {:not_used, not_used}}
  end

  defp with_not_used(answer, _, _), do: answer

  defp other({:refuted, example}, answer),
    do: %{answer | verdict: :refuted, kind: nil, example: example}

  defp other({kind, detail}, answer) when kind in [:unsupported, :wrong_example],
    do: %{answer | kind: kind, detail: detail}

  defp other(:trusted, answer),
    do: %{
      answer
      | verdict: :proved_if,
        kind: nil,
        assumptions: [{:trusted, elem(answer.claim, 1)}]
    }

  defp other({:open, state}, answer) do
    unknowns = if state, do: state.unknowns, else: []
    %{answer | unknowns: unknowns |> Enum.uniq() |> Enum.sort_by(&{&1.at.module, &1.at.line})}
  end

  defp other(_, answer), do: answer

  defp left({:proved, _, state} = result, settled),
    do: Enum.map(doubts(result, settled), &assumption/1) ++ State.walked(state)

  defp flat(leans),
    do: for({kind, functions} <- leans, function <- functions, do: {kind, function})

  defp assumption({:specs, id}), do: Specs.assumption(id)

  defp assumption({:ends, {_, module, name, arity}}),
    do: {:returns, {module, name, arity}, nil}

  defp assumption({:ensures, {_, module, name, arity}}), do: {:ensures, {module, name, arity}}
  defp assumption({:laws, law}), do: {:law, law}
end
