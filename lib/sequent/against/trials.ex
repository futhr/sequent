defmodule Sequent.Against.Trials do
  @moduledoc """
  Runs both versions of edited functions on the same random inputs.

  This comes before any proof. A difference that is found here is certain, comes with a call that shows it, and saves
  the search for a proof that does not exist.
  """

  alias Sequent.Calls
  alias Sequent.Generate
  alias Sequent.Peer
  alias Sequent.Program
  alias Sequent.Purity
  alias Sequent.Shapes
  alias Sequent.Specs
  alias Sequent.Types.Member

  @type trial :: %{
          runs: %{tried: non_neg_integer(), returned: non_neg_integer()},
          example: Sequent.Answer.example() | nil
        }

  # Smaller inputs are tried this many at a time, because the second VM has to change versions for each batch.
  @together 40

  @doc """
  Runs functions that can be run without harm in both versions. Others are missing in the result, and without a `:peer` all are.

  Options: `:peer`, a `Sequent.Peer`; `:runs`, how often each function is run.
  """
  @spec run(Program.t(), [mfa()], keyword()) :: %{mfa() => trial()}
  def run(program, edited, opts) do
    peer = opts[:peer]
    count = Keyword.get(opts, :runs, 400)

    work =
      for {module, name, arity} = function <- if(peer, do: edited, else: []),
          Enum.all?([:new, :old], &Purity.harmless?(program, {&1, module, name, arity})),
          {types, inputs} = inputs_for(program, function, count),
          inputs != [],
          do: {function, types, inputs}

    reachable = both_sides(for {function, _, _} <- work, do: function)

    results =
      if work == [] do
        []
      else
        inputs = for {function, _, inputs} <- work, do: {function, inputs}
        Peer.both(peer, inputs, Calls.modules(program, reachable))
      end

    for {{function, types, inputs}, pairs} <- Enum.zip(work, results), into: %{} do
      returned = Enum.count(pairs, &match?({{:returned, _}, {:returned, _}}, &1))

      {function,
       %{
         runs: %{tried: length(pairs), returned: returned},
         example: example(program, peer, function, types, Enum.zip(inputs, pairs))
       }}
    end
  end

  defp both_sides(functions),
    do:
      for(
        {module, name, arity} <- functions,
        side <- [:new, :old],
        do: {side, module, name, arity}
      )

  # Two different values say more than a value and an error, which is often only an input of the wrong type.
  defp example(program, peer, function, types, tried) do
    differs? =
      if Enum.any?(tried, fn {_, pair} -> two_values?(pair) end),
        do: &two_values?/1,
        else: &Peer.differ?/1

    with {arguments, _} <- Enum.find(tried, fn {_, pair} -> differs?.(pair) end) do
      reachable = Calls.modules(program, both_sides([function]))

      first_failing = fn candidates ->
        [pairs] = Peer.both(peer, [{function, candidates}], reachable)
        Enum.find_index(pairs, differs?)
      end

      search = &Generate.first_of(&1, @together, first_failing)
      smallest = Generate.shrink_with(program, types, arguments, search)
      [[{now, before}]] = Peer.both(peer, [{function, [smallest]}], reachable)
      %{arguments: smallest, outcome: now, before: before}
    end
  end

  defp two_values?(pair),
    do: match?({{:returned, _}, {:returned, _}}, pair) and Peer.differ?(pair)

  # With a `@spec` in both versions, inputs that both allow. Otherwise what the code of both seems to expect.
  defp inputs_for(program, {module, name, arity} = function, count) do
    sides = for side <- [:new, :old], do: {side, module, name, arity}

    literals =
      sides
      |> Enum.map(&Generate.literals(program, &1))
      |> Enum.reduce(&Map.merge(&1, &2, fn _, a, b -> Enum.uniq(a ++ b) end))

    options = [seed: function, count: count, literals: literals]

    if Specs.in_both?(program, function),
      do: allowed_by_specs(program, sides, options),
      else: expected_by_code(program, sides, options)
  end

  defp allowed_by_specs(program, sides, options) do
    [types, old_types] = Enum.map(sides, &Specs.arguments(program, &1))

    allowed? = fn arguments ->
      arguments
      |> Enum.zip(old_types)
      |> Enum.all?(fn {value, type} -> Member.of?(program, value, type) == true end)
    end

    case Generate.values(program, types, options) do
      {:ok, inputs} -> {types, Enum.filter(inputs, allowed?)}
      {:error, _} -> {types, []}
    end
  end

  defp expected_by_code(program, [{_, _, _, arity} | _] = sides, options) do
    case Generate.values(program, [Shapes.of(program, sides)], options) do
      {:ok, inputs} ->
        inputs = Enum.map(inputs, fn [arguments] -> Tuple.to_list(arguments) end)
        {List.duplicate({:form, :any}, arity), inputs}

      {:error, _} ->
        {[], []}
    end
  end
end
