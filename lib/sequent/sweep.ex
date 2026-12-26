defmodule Sequent.Sweep do
  @moduledoc """
  Asks what holds with nothing written.

  For each public function with a `@spec` there are two claims:

    * it never raises, for all arguments that fit the `@spec`;
    * what it returns fits the `@spec`.

  Each function is first run with random arguments. A failure that is found this way is real, and is shown with the
  arguments. Then its code is read, and the engine is asked.
  """

  alias Sequent.Answer
  alias Sequent.Claim
  alias Sequent.Contract
  alias Sequent.Engine
  alias Sequent.Engine.Session
  alias Sequent.Eval.Call
  alias Sequent.Program
  alias Sequent.Specs
  alias Sequent.State
  alias Sequent.Termination
  alias Sequent.Trial
  alias Sequent.Twin
  alias Sequent.Types
  alias Sequent.Types.Form
  alias Sequent.Types.Member

  @runs 400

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

    Twin.prepare(program, with_requires(program, functions), opts[:peer])

    with {:ok, answers} <- checked(program, functions, early, opts),
         {:ok, needs} <- Termination.collect(program, waiting(answers), opts),
         {:ok, kept} <- settle_specs(program, answers, needs, opts) do
      ending = needs |> Termination.settle(kept) |> named()
      kept = named(kept)
      settled? = &match?({:spec, function} when is_map_key(kept, function), &1)

      final =
        for answer <- answers do
          returns? = is_map_key(ending, elem(answer.claim, 1))
          better = if returns?, do: Termination.settled(answer), else: answer
          {final?(answer), Specs.drop(better, settled?)}
        end

      for {false, answer} <- final, do: report.(answer)
      {:ok, Enum.map(final, &elem(&1, 1))}
    end
  end

  # A function with `@requires` runs in the twin of its module, because the condition is only there.
  defp with_requires(program, functions) do
    for {_, module, _, _} = function <- functions,
        Contract.of(program, function, :requires) != [],
        uniq: true,
        do: module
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

  defp named(functions),
    do: Map.new(functions, fn {_, module, name, arity} -> {{module, name, arity}, true} end)

  defp checked(program, functions, report, opts) do
    with {:ok, answers} <-
           Engine.map(functions, opts, fn function, session ->
             {answers, session} = check(program, function, session, opts)
             report.(answers)
             {answers, session}
           end) do
      {:ok, Enum.concat(answers)}
    end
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
  @spec keep_specs(Program.t(), [Program.function_id()], keyword()) ::
          {:ok, %{Program.function_id() => Answer.t()}} | {:error, term()}
  def keep_specs(program, functions, opts) do
    with {:ok, answers} <-
           Engine.map(functions, opts, fn function, session ->
             {answers, session} = check(program, function, session, opts)
             {{function, List.last(answers)}, session}
           end),
         do: {:ok, Map.new(answers)}
  end

  @doc "Answers the claims about one function."
  @spec check(Program.t(), Program.function_id(), Claim.session(), keyword()) ::
          {[Answer.t()], Claim.session()}
  def check(program, function, session, opts \\ []) do
    claims =
      if raises_on_purpose?(program, function),
        do: [:keeps_spec],
        else: [:never_raises, :keeps_spec]

    {answers, session} =
      program
      |> Program.signatures(function)
      |> Enum.map_reduce(Session.forgive(session), fn signature, session ->
        failures = real_failures(program, function, signature, opts)
        ensured = Keyword.get(opts, :ensured, false)
        read(program, {function, ensured}, signature, failures, session)
      end)

    answers =
      for claim <- claims do
        answers |> Enum.map(& &1[claim]) |> together() |> located(program, function)
      end

    {answers, session}
  end

  # A `@spec` with several clauses makes one claim for each. The weakest answer counts, and all assumptions.
  defp together([answer]), do: answer

  defp together(answers) do
    weakest = Enum.max_by(answers, &Answer.rank(&1.verdict))
    %{weakest | assumptions: answers |> Enum.flat_map(& &1.assumptions) |> Enum.uniq()}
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

  defp read(program, {function, _} = asked, signature, failures, session) do
    claims = [:never_raises, :keeps_spec]

    refuted =
      for claim <- claims,
          example = failures[claim],
          into: %{},
          do: {claim, refuted(function, claim, example, failures)}

    cond do
      map_size(refuted) == length(claims) ->
        {refuted, session}

      # Arguments were made, and none of them passed.
      match?(%{tried: 0}, failures.runs) ->
        {both(function, :empty_requires, nil), session}

      true ->
        proved_or_not(program, asked, signature, {failures, refuted}, session)
    end
  end

  defp proved_or_not(program, {function, _} = asked, signature, {failures, refuted}, session) do
    {answers, session} =
      if Contract.of(program, function, :trusted) == [],
        do: strictest(program, asked, signature, session),
        else: {trusted(function), session}

    answers =
      Map.new(answers, fn {claim, answer} -> {claim, %{answer | runs: failures.runs}} end)

    {Map.merge(answers, refuted), session}
  end

  defp refuted(function, claim, example, failures) do
    %Answer{
      claim: claim(claim, function),
      verdict: :refuted,
      example: example,
      runs: failures.runs
    }
  end

  defp claim(kind, {_, module, name, arity}), do: {kind, {module, name, arity}}

  # First nothing is assumed about functions of the project. If that is not enough, their `@spec`s are believed, and each
  # one that was used is named in the answer.
  defp strictest(program, asked, signature, session) do
    {strict, session} = ask(program, asked, signature, false, session)

    if Enum.all?(strict, fn {_, answer} -> answer.verdict == :proved end) do
      {strict, session}
    else
      {trusting, session} = ask(program, asked, signature, true, session)
      {Map.merge(strict, trusting, fn _, a, b -> if better?(b, a), do: b, else: a end), session}
    end
  end

  defp better?(b, a), do: score(b) < score(a)
  defp score(answer), do: {Answer.rank(answer.verdict), length(answer.sites)}

  defp ask(program, {function, ensured}, {types, result, bounds}, trust_specs, session) do
    {side, module, _, _} = function
    scope = Form.scope(side, module, bounds)
    settings = [trust_specs: trust_specs, trust_ensures: ensured]
    state = %{State.new(program, settings) | side: side, module: module}

    {arguments, state} =
      Enum.map_reduce(types, state, fn type, state -> Types.input(state, {type, scope}) end)

    {allowed, state} = Call.allowed(state, function, arguments)
    {empty?, session} = Claim.empty?(session, state, allowed)

    if empty? do
      {both(function, :empty_requires, nil), session}
    else
      state |> State.fact(allowed) |> ask_read(function, arguments, {result, scope}, session)
    end
  catch
    {:sequent, :out_of_fuel} -> {both(function, :budget, :reading), session}
  end

  # `@trusted` says that no proof is wanted. What leans on this function then says so.
  defp trusted({_, module, name, arity} = function) do
    Map.new([:never_raises, :keeps_spec], fn claim ->
      {claim,
       %Answer{
         claim: claim(claim, function),
         verdict: :proved_if,
         assumptions: [{:trusted, {module, name, arity}}]
       }}
    end)
  end

  defp both(function, kind, detail) do
    Map.new([:never_raises, :keeps_spec], fn claim ->
      {claim,
       %Answer{claim: claim(claim, function), verdict: :unknown, kind: kind, detail: detail}}
    end)
  end

  defp ask_read(state, function, arguments, {result, scope}, session) do
    {value, state} = Call.read(state, function, arguments)
    {returns, session} = Claim.returns(session, state, claim(:never_raises, function))
    {fits, unchecked, state} = Types.goal(state, {result, scope}, value)

    {kept, session} =
      Claim.result(session, state, fits, %{returns | claim: claim(:keeps_spec, function)})

    kept =
      if kept.kind in [:open, :budget] and unchecked != [],
        do: %{kept | kind: :not_checkable, detail: unchecked},
        else: kept

    {%{never_raises: returns, keeps_spec: kept}, session}
  end

  # -- Running it --------------------------------------------------------------------------------

  # The first real failure for each claim, made smaller.
  defp real_failures(program, function, signature, opts) do
    case Trial.run(program, function, signature, Keyword.get(opts, :runs, @runs), opts[:peer]) do
      nil ->
        %{runs: nil}

      trial ->
        %{
          never_raises: Trial.example(program, trial, &match?({:raised, _, _}, &1)),
          keeps_spec: Trial.example(program, trial, &breaks_spec?(program, trial.result, &1)),
          runs: Trial.counts(trial)
        }
    end
  end

  defp breaks_spec?(program, type, {:returned, value}),
    do: Member.of?(program, value, type) == false

  defp breaks_spec?(_, _, _), do: false
end
