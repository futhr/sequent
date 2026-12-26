defmodule Sequent.Laws do
  @moduledoc """
  Answers the claims that a developer wrote: laws, and what functions ensure.

  A proof may lean on two things about functions of the project: that they keep their `@spec`, and that they return. Both
  are settled afterwards, by `Sequent.Specs` and `Sequent.Termination`. What cannot be settled is named in the answer.
  """

  alias Sequent.Answer
  alias Sequent.Contract
  alias Sequent.Engine
  alias Sequent.Engine.Session
  alias Sequent.Goal
  alias Sequent.Induction
  alias Sequent.Program
  alias Sequent.Specs
  alias Sequent.Sweep
  alias Sequent.Termination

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

  Options: `:on_answer`, a function that is called with each answer, and those of `Sequent.Engine.map/3`.
  """
  @spec run(Program.t(), [[Goal.t()]], keyword()) :: {:ok, [Answer.t()]} | {:error, term()}
  def run(program, claims, opts \\ []) do
    report = Keyword.get(opts, :on_answer, fn _ -> :ok end)

    with {:ok, found} <- Engine.map(claims, opts, &prove(program, &1, [], &2)),
         {:ok, settled} <- settle(program, found, opts),
         {:ok, found} <- without_doubts(program, claims, found, settled, opts),
         {:ok, settled} <- settle(program, found, opts) do
      answers = for {goal, results} <- found, do: answer(goal, results, settled)
      Enum.each(answers, report)
      {:ok, answers}
    end
  end

  defp prove(program, [goal | _] = goals, settings, session) do
    {results, session} =
      Enum.map_reduce(
        goals,
        Session.forgive(session),
        &Induction.prove(program, &1, &2, settings)
      )

    {{goal, results}, session}
  end

  # A proof may have used something that turned out not to hold. Often there is another one that does not need it.
  defp without_doubts(program, claims, found, settled, opts) do
    ask = fn {claim, {_, results} = before}, session ->
      case Enum.flat_map(results, &doubts(&1, settled)) do
        [] ->
          {before, session}

        doubts ->
          {{_, again} = after_doubts, session} =
            prove(program, claim, distrusted(doubts), session)

          {if(Enum.all?(again, &proved?/1), do: after_doubts, else: before), session}
      end
    end

    claims |> Enum.zip(found) |> Engine.map(opts, ask)
  end

  defp doubts({:proved, _, state}, settled) do
    for {kind, functions} <- [specs: state.trusted, ends: state.ends],
        function <- functions,
        function not in settled[kind],
        do: {kind, function}
  end

  defp doubts(_, _), do: []

  defp distrusted(doubts) do
    [
      distrusted_specs: Keyword.get_values(doubts, :specs),
      distrusted_ends: Keyword.get_values(doubts, :ends)
    ]
  end

  defp proved?(result), do: match?({:proved, _, _}, result)

  # What the proofs lean on, as far as it holds.
  defp settle(program, found, opts) do
    states = for {_, results} <- found, {:proved, _, state} <- results, do: state
    ends = Enum.flat_map(states, & &1.ends)

    with {:ok, needs} <- Termination.collect(program, ends, opts),
         specs =
           Enum.flat_map(states, & &1.trusted) ++ Enum.flat_map(needs, &elem(&1, 1).specs),
         {:ok, kept} <- Specs.settle(program, specs, %{}, &Sweep.keep_specs(program, &1, opts)) do
      {:ok, %{specs: kept, ends: MapSet.new(Termination.settle(needs, kept))}}
    end
  end

  defp answer(goal, results, settled) do
    answer = %Answer{
      claim: goal.claim,
      verdict: :unknown,
      kind: :open,
      file: goal.file,
      line: goal.line
    }

    if Enum.all?(results, &proved?/1) do
      assumptions = results |> Enum.flat_map(&left(&1, settled)) |> Enum.uniq()
      verdict = if assumptions == [], do: :proved, else: :proved_if
      %{answer | verdict: verdict, kind: nil, assumptions: Enum.sort(assumptions)}
    else
      answer
    end
  end

  defp left({:proved, _, state} = result, settled) do
    doubts =
      for {kind, {_, module, name, arity}} <- doubts(result, settled) do
        if kind == :specs,
          do: {:spec, {module, name, arity}},
          else: {:returns, {module, name, arity}, nil}
      end

    doubts ++ for {function, at} <- state.walks, do: {:walk, function, at}
  end
end
