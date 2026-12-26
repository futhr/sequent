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
  alias Sequent.Engine
  alias Sequent.Eval.Call
  alias Sequent.Program
  alias Sequent.State
  alias Sequent.Trial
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

  Options: `:runs`, how often each function is run; `:on_answer`, a function that is called with each answer as soon as
  it is final; and those of `Sequent.Engine.map/3`.
  """
  @spec run(Program.t(), [Program.function_id()], keyword()) ::
          {:ok, [Answer.t()]} | {:error, term()}
  def run(program, functions, opts \\ []) do
    report = Keyword.get(opts, :on_answer, fn _ -> :ok end)

    # An answer without assumptions is final at once. The others wait for the `@spec`s that they lean on.
    early = fn answers -> answers |> Enum.reject(&leans?/1) |> Enum.each(report) end

    with {:ok, found} <- checked(program, functions, early, opts),
         {:ok, helpers} <- helpers(program, found, MapSet.new(functions), opts) do
      kept = kept_specs(found ++ helpers)
      answers = Enum.map(found, &{leans?(&1), settle(&1, kept)})
      for {true, answer} <- answers, do: report.(answer)
      {:ok, Enum.map(answers, &elem(&1, 1))}
    end
  end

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

  # -- Assumed `@spec`s --------------------------------------------------------------------------

  defp leans?(answer), do: Enum.any?(answer.assumptions, &match?({:spec, _}, &1))

  defp leans_on(answers),
    do: for(answer <- answers, {:spec, function} <- answer.assumptions, uniq: true, do: function)

  # Checks the `@spec`s that answers lean on, then those that these lean on, and so on.
  defp helpers(program, answers, seen, opts) do
    missing =
      for {module, name, arity} <- leans_on(answers),
          function = {:new, module, name, arity},
          function not in seen and Program.own?(program, module) and
            Program.defined?(program, function),
          do: function

    if missing == [] do
      {:ok, []}
    else
      seen = MapSet.union(seen, MapSet.new(missing))

      with {:ok, found} <- checked(program, Enum.sort(missing), fn _ -> :ok end, opts),
           {:ok, more} <- helpers(program, found, seen, opts),
           do: {:ok, found ++ more}
    end
  end

  # The largest set of functions of which each keeps its `@spec` when the others in the set do. All of them then keep it:
  # a first result that breaks a `@spec` would have to come from calls that kept theirs.
  defp kept_specs(answers) do
    candidates =
      for %{claim: {:keeps_spec, function}, verdict: verdict} = answer <- answers,
          verdict in [:proved, :proved_if, :proved_if_returns],
          into: %{},
          do: {function, answer.assumptions}

    closed(candidates)
  end

  defp closed(candidates) do
    supported =
      Map.filter(candidates, fn {_, assumptions} ->
        Enum.all?(assumptions, &match?({:spec, f} when is_map_key(candidates, f), &1))
      end)

    if map_size(supported) == map_size(candidates), do: candidates, else: closed(supported)
  end

  defp settle(answer, kept) do
    assumptions =
      Enum.reject(
        answer.assumptions,
        &match?({:spec, function} when is_map_key(kept, function), &1)
      )

    verdict =
      if answer.verdict == :proved_if and assumptions == [], do: :proved, else: answer.verdict

    %{answer | assumptions: assumptions, verdict: verdict}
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
      |> Enum.map_reduce(session, fn signature, session ->
        failures = real_failures(program, function, signature, Keyword.get(opts, :runs, @runs))
        read(program, function, signature, failures, session)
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

  defp read(program, function, signature, failures, session) do
    claims = [:never_raises, :keeps_spec]

    refuted =
      for claim <- claims,
          example = failures[claim],
          into: %{},
          do: {claim, refuted(function, claim, example, failures)}

    if map_size(refuted) == length(claims) do
      {refuted, session}
    else
      {answers, session} = strictest(program, function, signature, session)

      answers =
        Map.new(answers, fn {claim, answer} -> {claim, %{answer | runs: failures.runs}} end)

      {Map.merge(answers, refuted), session}
    end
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
  defp strictest(program, function, signature, session) do
    {strict, session} = ask(program, function, signature, false, session)

    if Enum.all?(strict, fn {_, answer} -> answer.verdict == :proved end) do
      {strict, session}
    else
      {trusting, session} = ask(program, function, signature, true, session)
      {Map.merge(strict, trusting, fn _, a, b -> if better?(b, a), do: b, else: a end), session}
    end
  end

  defp better?(b, a), do: score(b) < score(a)
  defp score(answer), do: {Answer.rank(answer.verdict), length(answer.sites)}

  defp ask(program, function, {types, result, bounds}, trust_specs, session) do
    {side, module, _, _} = function
    scope = Form.scope(side, module, bounds)
    state = %{State.new(program, trust_specs: trust_specs) | side: side, module: module}

    {arguments, state} =
      Enum.map_reduce(types, state, fn type, state -> Types.input(state, {type, scope}) end)

    {value, state} = Call.read(state, function, arguments)
    {returns, session} = Claim.returns(session, state, claim(:never_raises, function))
    {fits, unchecked, state} = Types.goal(state, {result, scope}, value)

    {kept, session} =
      Claim.result(session, state, fits, %{returns | claim: claim(:keeps_spec, function)})

    kept =
      if kept.kind == :open and unchecked != [],
        do: %{kept | kind: :not_checkable, detail: unchecked},
        else: kept

    {%{never_raises: returns, keeps_spec: kept}, session}
  catch
    {:sequent, :out_of_fuel} ->
      answer =
        &%Answer{claim: claim(&1, function), verdict: :unknown, kind: :budget, detail: :reading}

      {%{never_raises: answer.(:never_raises), keeps_spec: answer.(:keeps_spec)}, session}
  end

  # -- Running it --------------------------------------------------------------------------------

  # The first real failure for each claim, made smaller.
  defp real_failures(program, function, signature, count) do
    case Trial.run(program, function, signature, count) do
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
