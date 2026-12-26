defmodule Sequent.Against.Changes do
  @moduledoc "Lists what changed between two versions of a program."

  alias Sequent.Identity
  alias Sequent.Program

  @type t :: %{
          edited: [mfa()],
          added: [mfa()],
          removed: [mfa()],
          specs: [mfa()],
          unreadable: [module()]
        }

  @doc """
  Lists what changed. Only functions whose own text changed count as edited, not all those that call them.

  `unreadable` lists the modules whose machine code changed although there is no code to read, such as a module that
  is written in Erlang. Nothing can be said about those.
  """
  @spec list(Program.t()) :: t()
  def list(program) do
    {new, old} = {functions(program, :new), functions(program, :old)}
    both = MapSet.intersection(new, old)
    [now, before] = for side <- [:new, :old], do: exported(program, side)

    %{
      edited:
        both |> Enum.filter(&Identity.edited?(program, &1)) |> without_builders() |> Enum.sort(),
      # For everybody outside of its module, a function that became private is gone.
      added: now |> MapSet.difference(before) |> Enum.sort(),
      removed: before |> MapSet.difference(now) |> Enum.sort(),
      specs: both |> Enum.filter(&spec_changed?(program, &1)) |> Enum.sort(),
      unreadable: Enum.filter(Program.modules(program, :new), &unreadable?(program, &1))
    }
  end

  # `__struct__/1` repeats the defaults, so it changes whenever `__struct__/0` does.
  defp without_builders(edited) do
    structs = for {module, :__struct__, 0} <- edited, do: {module, :__struct__, 1}
    edited -- structs
  end

  defp unreadable?(program, module) do
    problems = for side <- [:new, :old], do: Program.problem(program, side, module)

    :not_in_version not in problems and problems != [nil, nil] and
      not Program.same_code?(program, module)
  end

  @doc "The modules in which some function has another text, or that only one version has."
  @spec modules(Program.t()) :: [module()]
  def modules(program) do
    [new, old] = for side <- [:new, :old], do: Program.modules(program, side)

    Enum.filter(Enum.uniq(new ++ old), fn module ->
      names = for side <- [:new, :old], do: Program.functions(program, side, module)

      unreadable?(program, module) or match?([same, same], names) == false or
        Enum.any?(hd(names), fn {name, arity} ->
          Identity.edited?(program, {module, name, arity})
        end)
    end)
  end

  defp functions(program, side) do
    for module <- Program.modules(program, side),
        {name, arity} <- Program.functions(program, side, module),
        into: MapSet.new(),
        do: {module, name, arity}
  end

  defp exported(program, side) do
    for {module, name, arity} = function <- functions(program, side),
        MapSet.member?(Program.exports(program, side, module), {name, arity}),
        into: MapSet.new(),
        do: function
  end

  defp spec_changed?(program, {module, name, arity}) do
    [new, old] =
      for side <- [:new, :old], do: Program.signatures(program, {side, module, name, arity})

    without_positions(new) !== without_positions(old)
  end

  # The second element of a type is its position.
  defp without_positions(type)
       when is_tuple(type) and tuple_size(type) >= 2 and is_atom(elem(type, 0)) do
    type |> Tuple.to_list() |> List.delete_at(1) |> Enum.map(&without_positions/1)
  end

  defp without_positions(type) when is_tuple(type),
    do: type |> Tuple.to_list() |> Enum.map(&without_positions/1)

  defp without_positions(type) when is_list(type), do: Enum.map(type, &without_positions/1)

  defp without_positions(type) when is_map(type),
    do: Map.new(type, fn {key, value} -> {key, without_positions(value)} end)

  defp without_positions(type), do: type
end
