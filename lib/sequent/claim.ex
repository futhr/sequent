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
    if session.exhausted >= @most_exhausted do
      {:budget, session}
    else
      problem = Problem.holds(state, claim)

      case simpler(session, problem, opts) do
        {:proved, session} -> {:proved, session}
        {_, session} -> in_full(session, problem, opts)
      end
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

  @doc "Is there an accepted certificate for a claim that `holds/4` found to hold with `certificate: :later`?"
  @spec certified?(session(), State.t(), Term.t()) :: boolean()
  def certified?(_, _, true), do: true

  def certified?(session, state, claim) do
    problem = Problem.holds(state, claim)

    (problem.simpler != nil and Engine.certified?(session, problem.simpler)) or
      Engine.certified?(session, problem.text, reference: problem.reference)
  end

  @doc """
  Does the code that was read always return?

  A place for which `allowed?` says yes does not count. There something is raised on purpose, so the answer is about all other
  ways not to return.
  """
  @spec returns(session(), State.t(), Answer.claim(), (State.site() -> boolean())) ::
          {Answer.t(), session()}
  def returns(session, state, claim, allowed? \\ fn _ -> false end) do
    answer = %Answer{claim: claim, verdict: :proved, assumptions: assumptions(state)}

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

  `returns` is the answer to `returns/3`. Together they decide between `:proved` and `:proved_if_returns`.
  """
  @spec result(session(), State.t(), Term.t(), Answer.t()) :: {Answer.t(), session()}
  def result(session, state, condition, returns) do
    answer = %{
      returns
      | verdict: :proved,
        kind: nil,
        detail: nil,
        sites: [],
        assumptions: assumptions(state)
    }

    case holds(session, state, Term.any([state.raised, condition])) do
      {:proved, session} ->
        verdict =
          if returns.verdict in [:proved, :proved_if],
            do: returns.verdict,
            else: :proved_if_returns

        assumptions =
          if verdict == :proved_if_returns, do: answer.assumptions, else: returns.assumptions

        {%{answer | verdict: verdict, sites: returns.sites, assumptions: assumptions}, session}

      {:open, session} ->
        {%{answer | verdict: :unknown, kind: :open, unknowns: unknowns(state)}, session}

      {:budget, session} ->
        {%{answer | verdict: :unknown, kind: :budget, unknowns: unknowns(state)}, session}

      {outcome, session} ->
        {stopped(answer, outcome), session}
    end
  end

  @doc "The answer when the engine or the checker did not do their work."
  @spec stopped(Answer.t(), Engine.outcome()) :: Answer.t()
  def stopped(answer, {:failed, :timeout}), do: %{answer | verdict: :aborted, kind: :guard}
  def stopped(answer, outcome), do: %{answer | verdict: :aborted, kind: :engine, detail: outcome}

  # -- Place by place ----------------------------------------------------------------------------

  defp by_site(session, state, answer, outcome) do
    {remaining, session} =
      state.sites
      |> grouped()
      |> Enum.flat_map_reduce(session, fn site, session ->
        case holds(session, state, Term.negate(site.when)) do
          {:proved, session} -> {[], session}
          {_, session} -> {[site], session}
        end
      end)

    {foreign, own} = Enum.split_with(remaining, &State.unknown_reason?(&1.reason))
    answer = %{answer | sites: own ++ foreign, unknowns: unknowns(state)}

    cond do
      remaining == [] ->
        {conditional(answer), session}

      own == [] ->
        {conditional(%{
           answer
           | assumptions: Enum.map(foreign, &returning/1) ++ answer.assumptions
         }), session}

      outcome == :budget ->
        {%{answer | verdict: :unknown, kind: :budget}, session}

      Enum.all?(own, &State.broken_contract?(&1.reason)) ->
        {%{answer | verdict: :unknown, kind: :callee_requires}, session}

      true ->
        {%{answer | verdict: :unknown, kind: :open}, session}
    end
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
    |> Enum.sort_by(&{&1.at.module, &1.at.line, &1.reason})
  end

  defp returning(%{reason: {_, what}, at: at}), do: {:returns, what, at}

  defp conditional(%{assumptions: []} = answer), do: %{answer | verdict: :proved}
  defp conditional(answer), do: %{answer | verdict: :proved_if}

  defp assumptions(state) do
    specs = Enum.map(state.trusted, &Specs.assumption/1)
    walks = for {function, at} <- state.walks, do: {:walk, function, at}
    Enum.sort(specs) ++ Enum.sort(walks)
  end

  defp unknowns(state),
    do: state.unknowns |> Enum.uniq() |> Enum.sort_by(&{&1.at.module, &1.at.line})
end
