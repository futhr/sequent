defmodule Sequent.Claim do
  @moduledoc """
  Finds the answer to one claim about code that was read.

  A claim that is not proved is looked at place by place. Each place that may fail is asked about alone, and those
  that cannot be reached are left out. If only calls remain that are not understood, then the claim holds
  under the assumption that these calls return.
  """

  alias Sequent.Answer
  alias Sequent.Engine
  alias Sequent.Engine.Session
  alias Sequent.Problem
  alias Sequent.Specs
  alias Sequent.State
  alias Sequent.Term

  @type session :: Session.t()

  # After so many questions about one function that ran out of steps, the next ones are not asked.
  @most_exhausted 3

  @doc """
  Asks whether a condition always holds, given what the state knows. Options are those of `Sequent.Engine.prove/3`.

  A question that runs out of steps gets a second attempt with more of them, but only until one such attempt was in vain.
  Code that is too large for one question is mostly too large for the next. The caller starts the count again for each
  function, with `Sequent.Engine.Session.forgive/1`, so no answer depends on what was asked before.
  """
  @spec holds(session(), State.t(), Term.t(), keyword()) :: {Engine.outcome(), session()}
  def holds(session, state, claim, opts \\ [])
  def holds(session, _, true, _), do: {:proved, session}

  def holds(session, state, claim, opts) do
    if session.exhausted >= @most_exhausted,
      do: {:budget, session},
      else: asked(session, Problem.holds(state, claim), opts)
  end

  defp asked(%{exhausted: exhausted} = session, _, _) when exhausted >= @most_exhausted,
    do: {:budget, session}

  defp asked(session, problem, opts) do
    case simpler(session, problem, opts) do
      {:proved, session} -> {:proved, session}
      {_, session} -> in_full(session, problem, opts)
    end
  end

  # Whatever comes of this, the question in full is asked as if nothing had been asked before.
  defp simpler(session, %{simpler: nil}, _), do: {:open, session}

  defp simpler(session, %{simpler: text}, opts) do
    {outcome, asked} = Engine.prove(session, text, Keyword.merge(opts, retry: false))
    {outcome, %{asked | exhausted: session.exhausted}}
  end

  defp in_full(session, problem, opts) do
    opts = Keyword.merge([reference: problem.reference, retry: session.exhausted == 0], opts)
    {outcome, after_question} = Engine.prove(session, problem.text, opts)
    exhausted = if outcome == :proved, do: session.exhausted, else: after_question.exhausted
    {outcome, %{after_question | exhausted: exhausted}}
  end

  @doc "`:proved` if there is an accepted certificate for a claim that `holds/4` found to hold with `certificate: :later`."
  @spec certified(session(), State.t(), Term.t()) :: Engine.outcome()
  def certified(_, _, true), do: :proved

  def certified(session, state, claim) do
    problem = Problem.holds(state, claim)

    if problem.simpler != nil and Engine.certified(session, problem.simpler) == :proved,
      do: :proved,
      else: Engine.certified(session, problem.text, reference: problem.reference)
  end

  @doc """
  Does the code that was read always return?

  A place for which `allowed?` says yes does not count. There something is raised on purpose, so the answer is about all other
  ways not to return.
  """
  @spec returns(session(), State.t(), Answer.claim(), (State.site() -> boolean())) ::
          {Answer.t(), session()}
  def returns(session, state, claim, allowed? \\ fn _ -> false end) do
    answer = %Answer{
      claim: claim,
      verdict: :proved,
      assumptions: assumptions(state),
      leans_on: ensured(state)
    }

    case Enum.split_with(state.sites, allowed?) do
      {[], _} -> always(session, state, answer)
      {_, others} -> by_site(session, %{state | sites: others}, answer, :open)
    end
  end

  defp always(session, state, answer) do
    case holds(session, state, Term.negate(state.raised)) do
      {:proved, session} ->
        {conditional(answer), session}

      {{kind, _} = outcome, session} when kind in [:failed, :rejected] ->
        {stopped(answer, outcome), session}

      {outcome, session} ->
        by_site(session, state, answer, outcome)
    end
  end

  @doc """
  Does the claim hold whenever the code returns?

  `returns` is the answer to `returns/4` with the same `allowed?`. Together they decide between `:proved` and
  `:proved_if_returns`.
  """
  @spec result(session(), State.t(), Term.t(), Answer.t(), (State.site() -> boolean())) ::
          {Answer.t(), session()}
  def result(session, state, condition, returns, allowed? \\ fn _ -> false end) do
    answer = %{
      returns
      | verdict: :proved,
        kind: nil,
        detail: nil,
        sites: [],
        assumptions: assumptions(state),
        leans_on: ensured(state)
    }

    case holds(session, state, Term.any([state.raised, condition])) do
      {:proved, session} when returns.verdict in [:proved, :proved_if] ->
        {%{
           answer
           | verdict: returns.verdict,
             sites: returns.sites,
             assumptions: returns.assumptions
         }, session}

      {:proved, session} ->
        # This answer says where the call may fail to return, and a reader takes the list for complete.
        others = state.sites |> Enum.reject(allowed?) |> grouped()
        {more, session} = uncertain(session, state, others -- returns.sites)

        {own, foreign} =
          Enum.split_with(more ++ returns.sites, &(not State.unknown_reason?(&1.reason)))

        answer = %{answer | sites: in_order(own) ++ in_order(foreign)}

        # A broken `@requires` raises nothing. The code goes on, and nobody promised anything about what it returns.
        if Enum.any?(own, &State.broken_contract?(&1.reason)),
          do: {%{answer | verdict: :unknown, kind: :callee_requires}, session},
          else: {%{answer | verdict: :proved_if_returns}, session}

      {:open, session} ->
        {%{answer | verdict: :unknown, kind: :open, unknowns: unknowns(state)}, session}

      {:budget, session} ->
        {%{answer | verdict: :unknown, kind: :budget, unknowns: unknowns(state)}, session}

      {outcome, session} ->
        {stopped(answer, outcome), session}
    end
  end

  @doc """
  The answer after all questions about it. When there is no result, and some question got no answer because an engine was stopped
  or failed, then this may be the reason. So nothing is said about the code. A used up limit is told too.
  """
  @spec finished(Answer.t(), %{:trouble => Session.trouble() | nil, optional(atom()) => term()}) ::
          Answer.t()
  def finished(%{verdict: :unknown, kind: kind} = answer, session)
      when kind in [:open, :budget, :callee_requires] do
    case session.trouble do
      nil -> answer
      :budget -> if kind == :open, do: %{answer | kind: :budget}, else: answer
      trouble -> stopped(answer, trouble)
    end
  end

  def finished(answer, _), do: answer

  @doc "The answer when the engine or the checker did not do their work."
  @spec stopped(Answer.t(), Engine.outcome()) :: Answer.t()
  def stopped(answer, {:failed, :timeout}), do: %{answer | verdict: :aborted, kind: :guard}

  def stopped(answer, outcome) do
    setup? =
      match?({:failed, {kind, _}} when kind in [:missing, :unsupported_system], outcome) or
        match?({:failed, {:wrong_digest, _, _}}, outcome)

    kind = if setup?, do: :setup, else: :engine
    %{answer | verdict: :aborted, kind: kind, detail: outcome}
  end

  # -- Place by place ----------------------------------------------------------------------------

  # Most places are only left out because the engine says so. Whether there is a proof for each of them matters only when the
  # claim is proved in the end, so the certificates wait until then.
  defp by_site(session, state, answer, outcome) do
    sites = grouped(state.sites)

    {remaining, session} = reachable(session, state, sites)

    case decided(state, answer, outcome, remaining) do
      %{verdict: :unknown} = answer ->
        {answer, session}

      proved ->
        case uncertain(session, state, sites -- remaining) do
          {[], session} ->
            {proved, session}

          {more, session} ->
            {decided(state, answer, outcome, in_order(more ++ remaining)), session}
        end
    end
  end

  # Places at which something can go wrong, as far as the engine can tell. The questions do not depend on each other, so
  # others can help with them.
  defp reachable(session, state, sites) do
    problem = &Problem.holds(state, Term.negate(&1.when))

    {problems, session} =
      Engine.ahead(session, sites, fn site ->
        %{simpler: simpler, text: text} = problem = problem.(site)
        {problem, if(simpler, do: [simpler, text], else: [text])}
      end)

    {remaining, session} =
      sites
      |> Enum.zip(problems || Stream.map(sites, problem))
      |> Enum.flat_map_reduce(session, fn {site, problem}, session ->
        case asked(session, problem, certificate: :later) do
          {:proved, session} -> {[], session}
          {_, session} -> {[site], session}
        end
      end)

    {remaining, %{session | ahead: %{}}}
  end

  defp decided(state, answer, outcome, remaining) do
    {foreign, own} = Enum.split_with(remaining, &State.unknown_reason?(&1.reason))
    answer = %{answer | sites: own ++ foreign, unknowns: unknowns(state)}

    cond do
      remaining == [] ->
        conditional(answer)

      own == [] ->
        conditional(%{
          answer
          | assumptions: Enum.map(foreign, &returning/1) ++ answer.assumptions
        })

      outcome == :budget ->
        %{answer | verdict: :unknown, kind: :budget}

      Enum.all?(own, &State.broken_contract?(&1.reason)) ->
        %{answer | verdict: :unknown, kind: :callee_requires}

      true ->
        %{answer | verdict: :unknown, kind: :open}
    end
  end

  # The places among these for which there is no certificate that they cannot be reached.
  defp uncertain(session, state, sites) do
    outcomes = Engine.each(session, sites, &certified(session, state, Term.negate(&1.when)))
    session = Enum.reduce(outcomes, session, &Session.note(&2, &1))
    {for({site, outcome} <- Enum.zip(sites, outcomes), outcome != :proved, do: site), session}
  end

  @doc """
  Can it be shown that no input passes a condition? Then a claim about those that do says nothing.
  """
  @spec empty?(session(), State.t(), Term.t()) :: {boolean(), session()}
  def empty?(session, _, true), do: {false, session}

  def empty?(session, state, given) do
    {outcome, session} = holds(session, state, Term.negate(given))
    {outcome == :proved, session}
  end

  # The same place can be reached on several ways through the program.
  defp grouped(sites) do
    sites
    |> Enum.map(&%{&1 | reason: State.plain_reason(&1.reason)})
    |> Enum.group_by(&{&1.at, &1.reason})
    |> Enum.map(fn {_, [site | _] = same} ->
      %{site | when: Term.any(Enum.map(same, & &1.when))}
    end)
    |> in_order()
  end

  defp in_order(sites), do: Enum.sort_by(sites, &{&1.at.module, &1.at.line, &1.reason})

  defp returning(%{reason: {_, what}, at: at}), do: {:returns, what, at}

  defp conditional(%{assumptions: []} = answer), do: %{answer | verdict: :proved}
  defp conditional(answer), do: %{answer | verdict: :proved_if}

  defp assumptions(state) do
    specs = Enum.map(state.trusted, &Specs.assumption/1)
    Enum.sort(specs) ++ State.walked(state)
  end

  # An `@ensures` is only believed when there is a proof of it.
  defp ensured(state) do
    for {_, module, name, arity} <- Enum.sort(state.equations.ensured),
        do: {:ensures, {module, name, arity}}
  end

  defp unknowns(state),
    do: state.unknowns |> Enum.uniq() |> Enum.sort_by(&{&1.at.module, &1.at.line})
end
