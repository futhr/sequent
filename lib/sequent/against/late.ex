defmodule Sequent.Against.Late do
  @moduledoc """
  Finds changed functions that are called without being named.

  `Enum.sort(dates, Date)` calls `Date.compare/2`, `"\#{user}"` calls the implementation of `String.Chars` for that user, and
  `handler.run(event)` calls `run/1` in a module that only the caller knows. The text of such a function stays the same when the function
  that it ends up in was changed. So an answer about it has to say that it depends on the change.

  Which module it will be is not known, so each one counts that has a public function of this name. A call inside of a protocol only
  leads to implementations of that protocol.

  A module that only one of the versions has is no argument that both could be given, and does not count. An implementation for a type that
  both have does count, because it gives a value that was there before a new meaning.
  """

  alias Sequent.Against.Comparison
  alias Sequent.Calls
  alias Sequent.Program

  # These are given the name of a function as a value.
  @by_name [apply: 3, spawn: 3, spawn_link: 3, spawn_monitor: 3, spawn_opt: 4]

  # Every module has these. They tell about its code, and are different after any edit.
  @about_modules [__info__: 1, module_info: 0, module_info: 1]

  @doc "The changed functions that a function can end up in through a call that does not name them."
  @spec changed(Program.t(), mfa()) :: [mfa()]
  def changed(program, {module, name, arity}) do
    start = for side <- [:new, :old], do: {side, module, name, arity}

    program
    |> follow(start, %{}, MapSet.new())
    |> Enum.flat_map(&Comparison.changed_below(program, &1))
    |> Enum.uniq()
    |> Enum.sort()
  end

  defp follow(_, [], _, found), do: found

  defp follow(program, [function | rest], seen, found) when is_map_key(seen, function),
    do: follow(program, rest, seen, found)

  defp follow(program, [{side, _, _, _} = function | rest], seen, found) do
    {named, late} = calls(program, function)

    next =
      for {module, name, arity} <- named ++ late,
          do: {Program.side_of(program, side, module), module, name, arity}

    found = Enum.reduce(late, found, &MapSet.put(&2, &1))
    follow(program, next ++ rest, Map.put(seen, function, true), found)
  end

  # The functions that are named in the code, and those that a call without a name can lead to.
  defp calls(program, {_, module, _, _} = function) do
    Program.remember(program, {:late, function}, fn ->
      named = for {_, _, _} = call <- Calls.of(program, function) || [], do: call

      names =
        if Enum.any?(named, &by_name?/1),
          do: :any,
          else: Calls.unknown(program, function)

      {named, if(names == [], do: [], else: targets(program, module, names))}
    end)
  end

  defp by_name?({:erlang, name, arity}), do: {name, arity} in @by_name
  defp by_name?(_), do: false

  defp targets(program, caller, names) do
    protocol = if protocol?(program, caller), do: caller

    for {{name, arity}, modules} <- public(program),
        names == :any or {name, arity} in names,
        module <- modules,
        protocol == nil or implements?(module, protocol),
        do: {module, name, arity}
  end

  defp protocol?(program, module), do: Program.defined?(program, {:new, module, :__protocol__, 1})

  # An implementation is named after the protocol and the type.
  defp implements?(module, protocol),
    do: String.starts_with?(Atom.to_string(module), Atom.to_string(protocol) <> ".")

  # The modules that have a public function, for each name.
  defp public(program) do
    Program.remember(program, :public_in_versions, fn ->
      [new, old] = for side <- [:new, :old], do: MapSet.new(Program.modules(program, side))

      pairs =
        for {side, modules} <- [new: new, old: old],
            module <- modules,
            counts?(program, {side, module}, new, old),
            name <- Program.exports(program, side, module),
            name not in @about_modules,
            uniq: true,
            do: {name, module}

      Enum.group_by(pairs, &elem(&1, 0), &elem(&1, 1))
    end)
  end

  defp counts?(program, {side, module}, new, old) do
    if Program.defined?(program, {side, module, :__impl__, 1}),
      do: not one_sided?(type(program, {side, module}), new, old),
      else: not one_sided?(module, new, old)
  end

  defp one_sided?(module, new, old), do: module in new != module in old

  # `__impl__(:for)` gives the type.
  defp type(program, {side, module}) do
    Enum.find_value(Program.clauses(program, {side, module, :__impl__, 1}), fn
      {_, [:for], _, type} when is_atom(type) -> type
      _ -> nil
    end)
  end
end
