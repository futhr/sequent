defmodule Sequent.Against.Helpers do
  @moduledoc """
  Pairs extracted or renamed helpers across revisions.

  An edited function can stop calling one helper and start calling another. If the two do the same, they count as one
  function from then on.
  """

  alias Sequent.Against.Comparison
  alias Sequent.Against.IndirectCalls
  alias Sequent.Calls
  alias Sequent.Engine
  alias Sequent.Engine.Session
  alias Sequent.Identity
  alias Sequent.Program
  alias Sequent.Specs

  # Two helpers are compared when one of them took the place of the other. A large change has many such pairs.
  @most_pairs 120

  @doc "The helpers of the old version that do the same as one of the new version."
  @spec replaced(Program.t(), [mfa()], keyword()) ::
          {:ok, %{Program.function_id() => Program.function_id()}} | {:error, term()}
  def replaced(program, edited, opts) do
    pairs =
      edited |> Enum.flat_map(&candidates(program, &1)) |> Enum.uniq() |> Enum.take(@most_pairs)

    # Nothing may be assumed here. What could be written down speaks about two versions of one function, not about these.
    way = %{inputs: :any, assume: :nothing, trust_specs: false, read_packages: true}

    with {:ok, found} <-
           Engine.map(pairs, opts, fn {old, new}, session ->
             {outcome, _, session} =
               Comparison.equal(program, new, old, way, Session.forgive(session))

             {if(outcome == :proved and not late?(program, old, new), do: {old, new}), session}
           end) do
      # A helper has one replacement. Later ones for the same helper add nothing.
      {:ok, found |> Enum.reject(&is_nil/1) |> Enum.reverse() |> Map.new()}
    end
  end

  defp late?(program, {_, module, name, arity}, {_, new_module, new_name, _}) do
    Enum.any?(
      [{module, name, arity}, {new_module, new_name, arity}],
      &(IndirectCalls.changed(program, &1) != [])
    )
  end

  defp candidates(program, {module, name, arity}) do
    [new, old] =
      for side <- [:new, :old] do
        for {called, _, _} = call <- Calls.of(program, {side, module, name, arity}) || [],
            Program.modules(program, side) |> Enum.member?(called),
            do: call
      end

    for before <- old -- new,
        now <- new -- old,
        elem(before, 2) == elem(now, 2),
        {before, now} = {Specs.on_side(program, :old, before), Specs.on_side(program, :new, now)},
        Program.defined?(program, before) and Program.defined?(program, now),
        not Identity.shared?(program, Identity.of(program, before)),
        do: {before, now}
  end
end
