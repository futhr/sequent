defmodule Sequent.Induction.Prefix do
  @moduledoc """
  Strengthens a law about a list by checking every possible first element.

  Suppose a pulse toggles a lamp. A proof about a lamp that starts off
  cannot use that same hypothesis after a pulse, when the lamp is on.
  Asking about both `xs` and `[:pulse | xs]` gives the step both starting
  states without having to recognise the implementation of the switch.

  For a law `P`, let `H(xs)` mean `P(xs)` and every `P([a | xs])`.
  Prove `H([])` and `H(t) implies H([b | t])` for every allowed `b`.
  The one-element prefixes in the conclusion already occur in the
  hypothesis. Only the two-element prefixes need a new reading.
  The tail is unrestricted, so the step also holds for every proper tail.
  """

  alias Sequent.Claim
  alias Sequent.Goal
  alias Sequent.Program
  alias Sequent.State
  alias Sequent.Term
  alias Sequent.Types.Form
  alias Sequent.Value

  @max_elements 6
  @fuel 18_000

  @doc "Tries the complete base and step in a single problem. Returns `:open` on any missing case."
  @spec prove(Program.t(), Goal.t(), Claim.session(), keyword()) ::
          {{:proved, :prefix, State.t()} | :open, Claim.session()}
  def prove(program, goal, session, opts) do
    case alphabet(program, goal) do
      [] -> {:open, session}
      symbols -> check(program, goal, symbols, Enum.map(symbols, &[&1]), session, opts)
    end
  catch
    {:sequent, :out_of_fuel} -> {:open, session}
  end

  @doc "Tries the proposed prefixes only when every symbol belongs to the law's domain."
  @spec propose(Program.t(), Goal.t(), [Sequent.Tactic.word()], Claim.session(), keyword()) ::
          {{:proved, :prefix, State.t()} | :open, Claim.session()}
  def propose(program, goal, words, session, opts) do
    symbols = alphabet(program, goal)

    if symbols != [] and Enum.all?(words, fn word -> Enum.all?(word, &(&1 in symbols)) end),
      do: check(program, goal, symbols, words, session, opts),
      else: {:open, session}
  catch
    {:sequent, :out_of_fuel} -> {:open, session}
  end

  defp alphabet(program, %Goal{claim: {:law, _}, types: [type], requires: [], uses: []}) do
    case Form.of(program, type) do
      {:list, item, false} -> elements(program, Form.of(program, item))
      _ -> []
    end
  end

  defp alphabet(_, _), do: []

  defp elements(program, {:union, types}) when length(types) <= @max_elements do
    literals(Enum.map(types, &Form.of(program, &1)))
  end

  defp elements(_, form), do: literals([form])

  # Filtering out even one unsupported alternative would narrow the law.
  defp literals(forms) do
    Enum.reduce_while(forms, [], fn
      {:literal, x}, acc when is_atom(x) or is_integer(x) -> {:cont, [x | acc]}
      _, _ -> {:halt, []}
    end)
  end

  defp check(program, goal, symbols, words, session, opts) do
    state = %{State.new(program, fuel: @fuel) | module: goal.module}
    {tail, state} = State.fresh(state, :V)
    rest = Value.new(tail)
    {heads, state} = Enum.map_reduce(symbols, state, &State.literal(&2, &1))
    values = Map.new(Enum.zip(symbols, heads))
    prefixes = [[] | Enum.uniq(words)]

    next =
      for word <- prefixes,
          a <- symbols,
          more = List.insert_at(word, -1, a),
          more not in prefixes,
          do: more

    {base, state} = all(state, goal, prefixes, values, State.nothing())
    {hypothesis, state} = all(state, goal, prefixes, values, rest)
    {step, state} = all(state, goal, next, values, rest)
    claim = Term.all([base, Term.any([Term.negate(hypothesis), step])])

    case Claim.holds(session, state, claim, Keyword.take(opts, [:steps, :certificate])) do
      {:proved, session} -> {{:proved, :prefix, put_in(state.equations.asked, claim)}, session}
      {_, session} -> {:open, session}
    end
  end

  defp all(state, goal, prefixes, values, tail) do
    {claims, state} =
      Enum.map_reduce(prefixes, state, fn prefix, state ->
        {list, state} = State.list(state, Enum.map(prefix, &Map.fetch!(values, &1)), tail)
        {reading, state} = Goal.read(state, goal, [list], true)
        {Term.all([reading.returns, reading.holds]), state}
      end)

    {Term.all(claims), state}
  end
end
