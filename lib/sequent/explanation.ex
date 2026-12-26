defmodule Sequent.Explanation do
  @moduledoc """
  Says in a sentence what an answer means, and what can be done next.

  The long version of this is the guide "When the answer is unknown".
  """

  alias Sequent.Answer

  @doc """
  What the answer says about the code.

      iex> Sequent.Explanation.meaning(%Sequent.Answer{claim: {:law, {Shop, :adds_up, 2}}, verdict: :proved})
      "This is proved. It holds for every allowed input."
  """
  @spec meaning(Answer.t()) :: String.t()
  def meaning(%{verdict: :proved}),
    do: "This is proved. It holds for every allowed input."

  def meaning(%{verdict: :proved_if}),
    do: "This is proved, provided that something else holds which was not shown:"

  def meaning(%{verdict: :proved_if_returns}),
    do: "This holds for every call that returns. It was not shown that every call does."

  def meaning(%{verdict: :refuted}),
    do: "Either the code is wrong, or what is claimed about it."

  def meaning(%{verdict: :aborted}),
    do: "The check did not finish. This says nothing about the code."

  def meaning(%{verdict: :unknown}),
    do: "Sequent could not decide this. It says nothing against the code."

  @doc "What can be done next, if there is anything to do."
  @spec next(Answer.t()) :: [String.t()]
  def next(answer) do
    case steps(answer) do
      [] -> []
      [first | rest] -> ["Next: " <> first | Enum.map(rest, &("      " <> &1))]
    end
  end

  defp steps(%{verdict: :proved}), do: []

  defp steps(%{verdict: :refuted}),
    do: ["change the code or the claim. The next run tries this very call first."]

  defp steps(%{verdict: :aborted}),
    do: ["run it again. If it happens again, it is a mistake in Sequent."]

  defp steps(%{verdict: :proved_if}),
    do: [
      "if you know that the conditions hold, accept the claim in `.sequent.exs`, or use `--allow proved_if`."
    ]

  defp steps(%{verdict: :proved_if_returns}),
    do: ["look at the first place in the list. If it raises on purpose, say so with `@raises`."]

  defp steps(%{kind: :budget}),
    do: [
      "split the function where one part need not know how the other works, and give both a `@spec`."
    ]

  defp steps(%{kind: :not_checkable}),
    do: ["write the result type in more detail, for example without `term()`."]

  defp steps(%{kind: :callee_requires}),
    do: ["check the condition before the call, or ask it of your callers with `@requires`."]

  defp steps(%{kind: :empty_requires}),
    do: ["look at the `@requires`. If there is input that passes, give it with `@example`."]

  defp steps(%{kind: :wrong_example}), do: ["correct the example."]

  defp steps(%{kind: :never_returns}),
    do: ["look at the function. With none of the inputs did it give a result."]

  defp steps(%{kind: :refuted_assumption}),
    do: ["repair what is wrong there. Then this one is proved as well."]

  defp steps(%{kind: :unsupported}),
    do: ["pass the value in as an argument instead of asking for it in the condition."]

  defp steps(%{unknowns: [_ | _]}),
    do: [
      "for a function of yours in this list, say what it returns with a `@spec` or an `@ensures`.",
      "For one of a library, handle its result with a last clause, or call it outside of this function."
    ]

  defp steps(_),
    do: ["a step is missing. If you know which one, write it as a law and name it with `uses:`."]
end
