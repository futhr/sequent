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
         {:ok, found} <- with_ensures(program, found, opts),
         {:ok, settled} <- settle(program, found, opts),
         {:ok, found} <- without_doubts(program, found, settled, opts),
         {:ok, found} <- with_ensures(program, found, opts),
         {:ok, settled} <- settle(program, found, opts) do
      asked = Enum.take(found, length(claims))
      answers = for {[goal | _], results} <- asked, do: answer(goal, results, settled)
      Enum.each(answers, report)
      {:ok, answers}
    end
  end

  defp prove(program, goals, settings, session) do
    {results, session} =
      Enum.map_reduce(
        goals,
        Session.forgive(session),
        &Induction.prove(program, &1, &2, settings)
      )

    {{goals, results}, session}
  end

  # Adds the claims of functions that a proof leans on and that nobody asked about.
  defp with_ensures(program, found, opts) do
    there = for {[goal | _], _} <- found, uniq: true, do: goal.function
    needed = found |> states() |> Enum.flat_map(&leans(&1).ensures) |> Enum.uniq()

    case needed -- there do
      [] ->
        {:ok, found}

      missing ->
        claims =
          for function <- missing,
              contract <- Contract.of(program, function, :ensures),
              do: Goal.all(program, contract)

        with {:ok, more} <- Engine.map(claims, opts, &prove(program, &1, [], &2)),
             do: with_ensures(program, found ++ more, opts)
    end
  end

  defp states(found), do: for({_, results} <- found, {:proved, _, state} <- results, do: state)

  # What a proof takes for granted.
  defp leans(state),
    do: %{specs: state.trusted, ends: state.ends, ensures: state.equations.ensured}

  # A proof may have used something that turned out not to hold. Often there is another one that does not need it.
  defp without_doubts(program, found, settled, opts) do
    Engine.map(found, opts, fn {goals, results} = before, session ->
      case Enum.flat_map(results, &doubts(&1, settled)) do
        [] ->
          {before, session}

        doubts ->
          {{_, again} = after_doubts, session} =
            prove(program, goals, distrusted(doubts), session)

          {if(Enum.all?(again, &proved?/1), do: after_doubts, else: before), session}
      end
    end)
  end

  defp doubts({:proved, _, state}, settled) do
    for {kind, functions} <- leans(state),
        function <- functions,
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
         {:ok, kept} <- Specs.settle(program, specs, %{}, &Sweep.keep_specs(program, &1, opts)) do
      settled = %{
        specs: kept,
        ends: MapSet.new(Termination.settle(needs, kept)),
        ensures: MapSet.new()
      }

      {:ok, %{settled | ensures: MapSet.new(ensures(found, settled))}}
    end
  end

  # The functions that keep all of their `@ensures`. As with endings, this starts with those that need no other one and
  # goes up from there. Two functions that lean on each other never count.
  defp ensures(found, settled) do
    needs =
      for {function, claims} <- Enum.group_by(found, fn {[goal | _], _} -> goal.function end),
          function != nil,
          results = Enum.flat_map(claims, &elem(&1, 1)),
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

  defp answer(goal, results, settled) do
    answer = %Answer{
      claim: goal.claim,
      verdict: :unknown,
      kind: :open,
      file: goal.file,
      line: goal.line
    }

    cond do
      :empty in results ->
        %{answer | kind: :empty_requires}

      Enum.all?(results, &proved?/1) ->
        assumptions = results |> Enum.flat_map(&left(&1, settled)) |> Enum.uniq() |> Enum.sort()
        verdict = if assumptions == [], do: :proved, else: :proved_if
        %{answer | verdict: verdict, kind: nil, assumptions: assumptions}

      true ->
        answer
    end
  end

  defp left({:proved, _, state} = result, settled) do
    doubts =
      for {kind, {_, module, name, arity}} <- doubts(result, settled) do
        case kind do
          :specs -> {:spec, {module, name, arity}}
          :ends -> {:returns, {module, name, arity}, nil}
          :ensures -> {:ensures, {module, name, arity}}
        end
      end

    doubts ++ for {function, at} <- state.walks, do: {:walk, function, at}
  end
end
