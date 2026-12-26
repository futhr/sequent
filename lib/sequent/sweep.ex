defmodule Sequent.Sweep do
  @moduledoc """
  Asks what holds with nothing written.

  For each public function with a `@spec` there are two claims:

    * it never raises, for all arguments that fit the `@spec`;
    * what it returns fits the `@spec`.

  Each function is first run with random arguments. A failure that is found this way is real, and is shown with the
  arguments. Then its code is read, and the engine is asked. When a claim stays open, the engine often knows arguments with
  which it could fail. Those are run too, see `Sequent.Candidate`.
  """

  alias Sequent.Answer
  alias Sequent.Candidate
  alias Sequent.Claim
  alias Sequent.Contract
  alias Sequent.Earlier
  alias Sequent.Engine.Session
  alias Sequent.Errors
  alias Sequent.Eval.Call
  alias Sequent.Eval.Handed
  alias Sequent.Kept
  alias Sequent.Program
  alias Sequent.Specs
  alias Sequent.State
  alias Sequent.Term
  alias Sequent.Termination
  alias Sequent.Trial
  alias Sequent.Twin
  alias Sequent.Types
  alias Sequent.Types.Form
  alias Sequent.Types.Generic
  alias Sequent.Types.Member

  @claims [:never_raises, :keeps_spec]
  # So many places where a function may fail are tried with arguments from the engine.
  @most_tries 3

  @doc """
  The functions of some modules that a sweep asks about.

  Left out are functions without a `@spec`, and those that a macro or the compiler added.
  """
  @spec functions(Program.t(), [module()]) :: [Program.function_id()]
  def functions(program, modules) do
    for module <- modules,
        {name, arity} <- program |> Program.exports(:new, module) |> Enum.sort(),
        function = {:new, module, name, arity},
        Program.signatures(program, function) != [],
        written?(Program.clauses(program, function)),
        do: function
  end

  # The compiler notes where a definition comes from when it was made by a macro.
  defp written?([{meta, _, _, _} | _]), do: meta[:context] == nil
  defp written?(_), do: false

  @doc """
  Answers both claims for each function, in the order of the functions.

  An answer may lean on the `@spec` of another function in the project. That `@spec` is then checked too, even when the
  function is private. If it holds, the assumption is dropped from the answer.

  Options: `:runs`, how often each function is run; `:peer`, a `Sequent.Peer` in which it runs; `:ensured`, the functions
  that are known to keep their `@ensures`; `:on_answer`, a function that is called with each answer as soon as it is final;
  and those of `Sequent.Engine.map/3`.
  """
  @spec run(Program.t(), [Program.function_id()], keyword()) ::
          {:ok, [Answer.t()]} | {:error, term()}
  def run(program, functions, opts \\ []) do
    report = Keyword.get(opts, :on_answer, fn _ -> :ok end)

    # An answer that cannot get better is final at once. The others wait until all that they lean on is settled.
    early = fn answers -> answers |> Enum.filter(&final?/1) |> Enum.each(report) end

    with {:ok, answers} <- checked(program, functions, early, opts),
         {:ok, needs} <- Termination.collect(program, waiting(answers), opts),
         {:ok, %{kept: kept, refuted: refuted, models: models}} <-
           settle_specs(program, answers, needs, opts) do
      ending =
        for {_, module, name, arity} = function <- Termination.settle(needs, kept),
            into: %{},
            do: {{module, name, arity}, Termination.models(needs, function, models)}

      settled = MapSet.new(kept, &Specs.assumption/1)
      models = Map.new(models, fn {id, models} -> {Specs.assumption(id), models} end)
      refuted = MapSet.new(refuted, &Specs.assumption/1)

      final =
        for answer <- answers do
          better =
            case ending[elem(answer.claim, 1)] do
              nil -> answer
              needed -> Termination.settled(answer, needed)
            end

          {final?(answer),
           better
           |> Specs.drop(&(&1 in settled), models)
           |> Specs.without_refuted(&(&1 in refuted))}
        end

      for {false, answer} <- final, do: report.(answer)
      {:ok, Enum.map(final, &elem(&1, 1))}
    end
  end

  defp final?(%{verdict: :refuted}), do: true
  defp final?(%{verdict: :proved}), do: true
  defp final?(_), do: false

  # Functions of which it is not known yet that they return. One that was seen to raise is not asked about.
  defp waiting(answers) do
    by_function = Enum.group_by(answers, &elem(&1.claim, 1))

    for {{module, name, arity}, answers} <- by_function,
        not Enum.all?(answers, &final?/1),
        not Enum.any?(answers, &match?(%{claim: {:never_raises, _}, verdict: :refuted}, &1)),
        do: {:new, module, name, arity}
  end

  defp checked(program, functions, report, opts) do
    work = %{
      before: &prepare(program, &1, opts),
      known: report,
      ask: fn function, session ->
        {answers, session} = check(program, function, session, opts)
        report.(answers)
        {answers, session}
      end
    }

    with {:ok, answers} <- Kept.each(program, {{:sweep, opts[:runs]}, functions}, opts, work),
         do: {:ok, Enum.concat(answers)}
  end

  defp prepare(program, functions, opts) do
    modules =
      for {_, module, _, _} = function <- functions,
          Trial.needs_twin?(program, function),
          uniq: true,
          do: module

    Twin.prepare(program, modules, opts[:peer])
  end

  defp settle_specs(program, answers, needs, opts) do
    needed =
      Enum.map(Specs.needed(answers), &Specs.on_side(program, :new, &1)) ++
        Enum.flat_map(needs, fn {_, %{specs: specs}} -> specs end)

    known =
      for %{claim: {:keeps_spec, {m, f, a}}} = answer <- answers,
          into: %{},
          do: {{:new, m, f, a}, answer}

    Specs.settle(program, needed, known, &keep_specs(program, &1, opts))
  end

  @doc "Answers only the claim that these functions keep their `@spec`s, by function. A function can be of either side."
  @spec keep_specs(Program.t(), [Specs.id()], keyword()) ::
          {:ok, %{Specs.id() => Answer.t()}} | {:error, term()}
  def keep_specs(program, ids, opts) do
    key = &{:keeps_spec, &1, Keyword.take(opts, [:ensured, :runs])}
    missing = Enum.filter(ids, &(Program.recall(program, key.(&1)) == :error))

    work = %{
      before: fn ids -> prepare(program, Enum.map(ids, &Generic.function/1), opts) end,
      known: & &1,
      ask: &keeps_spec(program, &1, &2, opts)
    }

    with {:ok, answers} <- Kept.each(program, {{:keeps_spec, opts[:runs]}, missing}, opts, work) do
      for {id, answer} <- Enum.zip(missing, answers), do: Program.put(program, key.(id), answer)
      {:ok, Map.new(ids, &{&1, program |> Program.recall(key.(&1)) |> elem(1)})}
    end
  end

  # Something else leans on this one. For that it is enough that no result breaks the `@spec`, even if there is none.
  defp keeps_spec(program, id, session, opts) do
    {[answer], session} =
      check(program, id, [:keeps_spec], session, [{:no_result_needed, true} | opts])

    {answer, session}
  end

  @doc """
  What is asked about a function. Where raising is the point, that is no question, unless `@raises` says which exceptions
  are meant.
  """
  @spec claims(Program.t(), Program.function_id()) :: [:never_raises | :keeps_spec]
  def claims(program, function) do
    if Contract.raises(program, function) == [] and raises_on_purpose?(program, function),
      do: [:keeps_spec],
      else: [:never_raises, :keeps_spec]
  end

  @doc "Answers the claims about one function, or about one with a general `@spec` for the types at hand."
  @spec check(Program.t(), Specs.id(), Claim.session(), keyword()) ::
          {[Answer.t()], Claim.session()}
  def check(program, id, session, opts \\ []) do
    check(program, id, claims(program, Generic.function(id)), session, opts)
  end

  defp check(program, id, claims, session, opts) do
    function = Generic.function(id)
    except = Contract.raises(program, function)

    {answers, session} =
      program
      |> Generic.signatures(id)
      |> Enum.map_reduce(session |> Session.forgive() |> Session.calm(), fn signature, session ->
        {failures, session} =
          real_failures(program, function, signature, except, session, opts)

        settings = [
          generic_specs: id != function,
          trust_ensures: Keyword.get(opts, :ensured, false)
        ]

        result? = not Keyword.get(opts, :no_result_needed, false)

        asked = %{
          function: function,
          claims: claims,
          settings: settings,
          result?: result?,
          silent?: result? and silent?(failures.runs),
          try: failures[:try],
          on_purpose: on_purpose(except, claims)
        }

        read(program, asked, signature, failures, session)
      end)

    answers =
      for claim <- claims do
        answer =
          answers
          |> Enum.map(& &1[claim])
          |> together()
          |> Claim.finished(session)
          |> located(program, function)

        if claim == :never_raises, do: %{answer | except: except}, else: answer
      end

    for %{verdict: :refuted} = answer <- answers,
        do: Earlier.keep(session.store, answer.claim, answer.example)

    {answers, session}
  end

  # The places where something is raised as it should be.
  defp on_purpose([], claims),
    do: if(:never_raises in claims, do: fn _ -> false end, else: &Errors.sure?/1)

  defp on_purpose(except, _), do: &(Errors.of(&1) in except)

  defp silent?(%{tried: tried, returned: 0}) when tried > 0, do: true
  defp silent?(_), do: false

  # A `@spec` with several clauses makes one claim for each. The weakest answer counts, and all assumptions.
  defp together([answer]), do: answer

  defp together(answers) do
    weakest = Enum.max_by(answers, &Answer.rank(&1.verdict))
    all = fn field -> answers |> Enum.flat_map(&Map.fetch!(&1, field)) |> Enum.uniq() end
    %{weakest | assumptions: all.(:assumptions), leans_on: all.(:leans_on)}
  end

  defp located(answer, program, {side, module, _, _} = function) do
    [{meta, _, _, _} | _] = Program.clauses(program, function)
    %{answer | file: Program.file(program, side, module), line: meta[:line]}
  end

  # Names that end in `!`, and results of the type `no_return()`, promise to raise.
  defp raises_on_purpose?(program, {_, _, name, _} = function) do
    name |> Atom.to_string() |> String.ends_with?("!") or
      Enum.any?(Program.signatures(program, function), fn {_, result, _} ->
        never_returns?(result)
      end)
  end

  defp never_returns?({:type, _, name, []}) when name in [:no_return, :none], do: true
  defp never_returns?({:type, _, :union, types}), do: Enum.any?(types, &never_returns?/1)
  defp never_returns?(_), do: false

  # -- Reading the code --------------------------------------------------------------------------

  defp read(program, asked, signature, failures, session) do
    %{function: function, claims: claims} = asked

    refuted =
      for claim <- claims,
          example = failures[claim],
          into: %{},
          do: {claim, refuted(function, claim, example, failures)}

    cond do
      failures.wrong != [] and asked.result? ->
        {unknown(asked, :wrong_example, failures.wrong), session}

      map_size(refuted) == length(claims) ->
        {refuted, session}

      # Arguments were made, and none of them passed.
      match?(%{tried: 0}, failures.runs) ->
        {asked |> unknown(:empty_requires, nil) |> with_runs(failures), session}

      true ->
        proved_or_not(program, asked, signature, {failures, refuted}, session)
    end
  end

  defp proved_or_not(program, asked, signature, {failures, refuted}, session) do
    {answers, session} =
      if Contract.of(program, asked.function, :trusted) == [],
        do: strictest(program, asked, signature, session),
        else: {trusted(asked), session}

    # An answer that says nothing rests on nothing.
    answers =
      Map.new(answers, fn {claim, answer} ->
        nothing = %{answer | assumptions: [], leans_on: []}
        {claim, if(answer.verdict == :unknown, do: nothing, else: answer)}
      end)

    {answers |> with_runs(failures) |> Map.merge(refuted), session}
  end

  defp with_runs(answers, failures),
    do: Map.new(answers, fn {claim, answer} -> {claim, %{answer | runs: failures.runs}} end)

  defp refuted(function, claim, example, failures) do
    %Answer{
      claim: claim(claim, function),
      verdict: :refuted,
      example: example,
      runs: failures.runs
    }
  end

  defp claim(kind, {_, module, name, arity}), do: {kind, {module, name, arity}}

  # First the `@spec`s of functions of the project are believed. Where even that is not enough, nothing else is. Where it is, and
  # some were used, the same is tried without them. What is left is named in the answer.
  defp strictest(program, asked, signature, session) do
    {trusting, session} = ask(program, asked, signature, true, session)

    cond do
      Enum.all?(trusting, fn {_, answer} -> enough?(answer, asked) and not believes?(answer) end) ->
        {trusting, session}

      Enum.all?(trusting, fn {_, answer} -> hopeless?(answer) end) ->
        with_conditions(program, asked, signature, trusting, session)

      true ->
        # The questions are smaller now, so those that ran out of steps do not count.
        {strict, session} = ask(program, asked, signature, false, Session.forgive(session))

        if Enum.all?(strict, fn {_, answer} -> enough?(answer, asked) end),
          do: {strict, session},
          else: with_conditions(program, asked, signature, best(strict, trusting), session)
    end
  end

  # Whether a `@spec` is kept can be known without knowing that the function returns.
  defp enough?(%{verdict: verdict}, _) when verdict in [:refuted, :proved], do: true
  defp enough?(%{verdict: :proved_if, assumptions: assumptions}, _), do: assumptions == []
  defp enough?(answer, asked), do: answer.verdict == :proved_if_returns and not asked.result?

  defp believes?(answer),
    do: Enum.any?(answer.assumptions, &(is_tuple(&1) and elem(&1, 0) in [:spec, :spec_for]))

  # With less to go by, more can go wrong. A question that was too large is another matter: it gets smaller.
  defp hopeless?(answer), do: answer.verdict == :unknown and answer.kind != :budget

  defp with_conditions(program, asked, signature, best, session) do
    if Enum.any?(best, fn {_, answer} -> condition_open?(answer) end) do
      asked = %{asked | settings: [{:equations, true} | asked.settings]}
      {split, session} = ask(program, asked, signature, true, session)
      {best(best, split), session}
    else
      {best, session}
    end
  end

  defp best(before, now),
    do: Map.merge(before, now, fn _, a, b -> if better?(b, a), do: b, else: a end)

  # The condition of a call is in the way. `Sequent.Eval.Call.follow/3` says what helps with that.
  defp condition_open?(answer), do: Enum.any?(answer.sites, &State.broken_contract?(&1.reason))

  defp better?(_, %{verdict: :refuted}), do: false
  defp better?(%{verdict: :refuted}, _), do: true
  defp better?(b, a), do: score(b) < score(a)
  defp score(answer), do: {Answer.rank(answer.verdict), length(answer.sites)}

  defp ask(program, asked, {_, result, _} = signature, trust_specs, session) do
    settings = [{:trust_specs, trust_specs} | asked.settings]
    {arguments, allowed, scope, state} = start(program, asked.function, signature, settings)
    {empty?, session} = Claim.empty?(session, state, allowed)

    if empty? do
      {unknown(asked, :empty_requires, nil), session}
    else
      state |> State.fact(allowed) |> ask_read(asked, arguments, {result, scope}, session)
    end
  catch
    {:sequent, :out_of_fuel} -> {unknown(asked, :budget, :reading), session}
  end

  # Values for the arguments, each with its type, and the condition that they are allowed.
  defp start(program, {side, module, _, _} = function, {types, _, bounds}, settings) do
    scope = Form.scope(side, module, bounds)
    state = %{State.new(program, settings) | side: side, module: module}
    types = Enum.map(types, &{&1, scope})
    {arguments, state} = Enum.map_reduce(types, state, &Types.input(&2, &1))
    state = if state.settings.equations, do: Call.follow(state, function, arguments), else: state
    {allowed, state} = Call.allowed(state, function, arguments)
    {Enum.zip(arguments, types), allowed, scope, state}
  end

  # `@trusted` says that no proof is wanted. What leans on this function then says so.
  defp trusted(%{function: {_, module, name, arity} = function, claims: claims}) do
    Map.new(claims, fn claim ->
      {claim,
       %Answer{
         claim: claim(claim, function),
         verdict: :proved_if,
         assumptions: [{:trusted, {module, name, arity}}]
       }}
    end)
  end

  defp unknown(%{function: function, claims: claims}, kind, detail) do
    Map.new(claims, fn claim ->
      {claim,
       %Answer{claim: claim(claim, function), verdict: :unknown, kind: kind, detail: detail}}
    end)
  end

  defp ask_read(state, asked, arguments, {result, scope}, session) do
    function = asked.function
    {value, state} = Call.read(state, function, Enum.map(arguments, &elem(&1, 0)))
    state = Handed.out(state, function, value, {result, scope})

    {returns, session} =
      if asked.result?,
        do: Claim.returns(session, state, claim(:never_raises, function), asked.on_purpose),
        else: {unknown(asked, :open, nil).keeps_spec, session}

    {fits, unchecked, state} = Types.goal(state, {result, scope}, value)

    {kept, session} =
      Claim.result(
        session,
        state,
        fits,
        %{returns | claim: claim(:keeps_spec, function)},
        asked.on_purpose
      )

    kept =
      if kept.kind in [:open, :budget] and unchecked != [],
        do: %{kept | kind: :not_checkable, detail: unchecked},
        else: kept

    {kept, session} =
      if asked.silent?, do: with_result(state, kept, result, session), else: {kept, session}

    wrong = Term.all([Term.negate(state.raised), Term.negate(fits)])

    %{never_raises: returns, keeps_spec: kept}
    |> Map.take(asked.claims)
    |> Enum.map_reduce(session, &refuted_or_not(&2, state, asked, {arguments, wrong}, &1))
    |> then(fn {answers, session} -> {Map.new(answers), session} end)
  end

  # The engine often knows with which arguments a claim could fail. Whether it does is seen by running the code.
  defp refuted_or_not(session, _, %{try: nil}, _, answered), do: {answered, session}

  defp refuted_or_not(session, state, asked, {arguments, wrong}, {claim, answer}) do
    conditions =
      case {claim, answer.verdict} do
        {:never_raises, :unknown} ->
          answer.sites |> own() |> Enum.map(& &1.when) |> Enum.take(@most_tries)

        {:keeps_spec, :unknown} ->
          [wrong]

        _ ->
          []
      end

    Enum.reduce_while(conditions, {{claim, answer}, session}, fn condition, {answered, session} ->
      {inputs, session} = Candidate.find(session, state, arguments, condition)

      case asked.try.(claim, inputs) do
        {:failed, example} ->
          refuted = refuted(asked.function, claim, example, %{runs: nil})
          {:halt, {{claim, refuted}, session}}

        {:passed, arguments} ->
          {:cont, {put_in(answered, [Access.elem(1), Access.key(:stuck_at)], arguments), session}}

        nil ->
          {:cont, {answered, session}}
      end
    end)
  end

  defp own(sites), do: Enum.reject(sites, &State.unknown_reason?(&1.reason))

  # No run gave a result. If there never is one, then nothing was said about it, unless that is just what the `@spec` says.
  defp with_result(state, %{verdict: verdict} = kept, result, session)
       when verdict in [:proved, :proved_if, :proved_if_returns] do
    case {Claim.holds(session, state, state.raised), never_returns?(result)} do
      {{:proved, session}, true} ->
        {%{kept | verdict: :proved, sites: []}, session}

      {{:proved, session}, false} ->
        nothing = %{kept | sites: [], assumptions: [], leans_on: []}
        {%{nothing | verdict: :unknown, kind: :never_returns}, session}

      {{_, session}, _} ->
        {kept, session}
    end
  end

  defp with_result(_, kept, _, session), do: {kept, session}

  # -- Running it --------------------------------------------------------------------------------

  # The first real failure for each claim, made smaller, and how to try more arguments.
  defp real_failures(program, function, signature, except, session, opts) do
    runs = Keyword.get(opts, :runs, Trial.default_runs())
    wrong = if runs > 0, do: Trial.examples(program, function, opts[:peer]).refused, else: []

    case Trial.run(program, function, signature, runs, opts[:peer]) do
      nil ->
        {%{runs: nil, wrong: wrong}, session}

      trial ->
        earlier = Earlier.inputs(session.store, Enum.map(@claims, &claim(&1, function)))
        trial = Trial.first(program, trial, earlier)
        {trial, session} = enough(program, function, signature, trial, session)

        wrong? = fn
          :never_raises -> &raises?(&1, except)
          :keeps_spec -> &breaks_spec?(program, trial.result, &1)
        end

        {%{
           never_raises: Trial.example(program, trial, wrong?.(:never_raises)),
           keeps_spec: Trial.example(program, trial, wrong?.(:keeps_spec)),
           runs: Trial.counts(trial),
           try: &Trial.confirm(program, trial, &2, wrong?.(&1)),
           wrong: wrong
         }, session}
    end
  end

  # When few random arguments pass `@requires`, the engine is asked for some that do.
  defp enough(program, function, signature, trial, session) do
    Trial.enough(program, trial, session, fn count, session ->
      {arguments, allowed, _, state} = start(program, function, signature, trust_specs: true)
      Candidate.find(session, state, arguments, allowed, count)
    end)
  catch
    {:sequent, :out_of_fuel} -> {trial, session}
  end

  defp raises?({:raised, _, _} = outcome, except), do: not Errors.raised?(outcome, except)
  defp raises?(_, _), do: false

  defp breaks_spec?(program, type, {:returned, value}),
    do: Member.of?(program, value, type) == false

  defp breaks_spec?(_, _, _), do: false
end
