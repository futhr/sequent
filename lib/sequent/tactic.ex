defmodule Sequent.Tactic do
  @moduledoc """
  Proposes proof steps for a law that automatic search leaves open.

  Implement `plan/1` in a module available when the law compiles. Return
  steps in the order to try them, or `[]` to decline. For a loop that
  cycles through three states, one and two ticks can expose the two
  starting states that the original law never mentions.

      defmodule ThreeStates do
        @behaviour Sequent.Tactic

        @impl true
        def plan(%{arguments: [_]}) do
          [Sequent.Tactic.prefixes([[:tick], [:tick, :tick]])]
        end

        def plan(_), do: []
      end

  Add `tactics: [ThreeStates]` to the law. Each law accepts up to four
  modules and four steps in total. Plans run during ordinary Elixir
  compilation, so use trusted modules and keep them deterministic.
  Only the resulting data reaches proof search. Sequent checks the
  original law and every obligation the step adds.
  """

  @type context :: %{law: atom(), arguments: [atom()]}
  @type word :: [atom() | integer(), ...]
  @type step :: {:prefixes, [word(), ...]} | {:induct, {[pos_integer(), ...], 1 | 2}}
  @type plan :: [{module(), step()}]

  @doc "Returns proposals for a law at compile time. Argument names follow source order."
  @callback plan(context()) :: [step()]

  @doc """
  Strengthens a list law by prepending each of the given words.

  The law must take a single proper list of up to six possible literal
  atoms or integers, with no `requires:` or `uses:`. The list may have
  any length, including zero. Give one to six words of one to four
  symbols each. Sequent adds the empty word and checks every possible
  next symbol, including symbols absent from the proposal.
  """
  @spec prefixes([word(), ...]) :: step()
  def prefixes(words), do: {:prefixes, words}

  @doc """
  Tries induction on the named positions, counting from one.
  Depth two also splits the arguments of recursive calls.
  Sequent chooses and checks a decreasing measure for the instances.
  """
  @spec induct([pos_integer(), ...], 1 | 2) :: step()
  def induct(positions, depth \\ 1), do: {:induct, {positions, depth}}

  @doc false
  @spec collect!(term(), arity(), Macro.Env.t()) :: plan()
  def collect!(plans, arity, env) do
    with true <- Enum.all?(plans, &valid_size?/1),
         plan = for({mod, steps} <- plans, step <- steps, do: {mod, step}),
         true <- valid?(plan, arity) do
      plan
    else
      _ ->
        raise CompileError,
          file: env.file,
          line: env.line,
          description: "Invalid tactic plan. Return up to four Sequent.Tactic steps per law."
    end
  end

  defp valid_size?({_, steps}) when is_list(steps) and length(steps) <= 4, do: true
  defp valid_size?(_), do: false

  @doc false
  @spec valid?(term(), arity()) :: boolean()
  def valid?(plan, arity) when is_list(plan) and length(plan) <= 4 do
    Enum.all?(plan, fn
      {mod, step} when is_atom(mod) -> valid_step?(step, arity)
      _ -> false
    end)
  end

  def valid?(_, _), do: false

  defp valid_step?({:induct, {slots, depth}}, arity)
       when depth in [1, 2] and is_list(slots) and slots != [] and length(slots) <= arity do
    Enum.uniq(slots) == slots and Enum.all?(slots, &(is_integer(&1) and &1 >= 1 and &1 <= arity))
  end

  defp valid_step?({:prefixes, words}, 1) when is_list(words) and length(words) in 1..6,
    do: Enum.all?(words, &word?/1)

  defp valid_step?(_, _), do: false

  defp word?(xs) when is_list(xs) and length(xs) in 1..4,
    do: Enum.all?(xs, &(is_atom(&1) or is_integer(&1)))

  defp word?(_), do: false
end
