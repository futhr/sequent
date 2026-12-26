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

  # Every module can have these, and no code that runs calls them without saying so.
  @about_modules [__info__: 1, module_info: 0, module_info: 1, behaviour_info: 1]

  # These ask a module for the defaults of its struct.
  @structs [
    {Kernel, :struct, 1},
    {Kernel, :struct, 2},
    {Kernel, :struct!, 1},
    {Kernel, :struct!, 2}
  ]
  @defaults [{nil, :__struct__, 0}, {nil, :__struct__, 1}]

  @typedoc "What is known about a call: the module, the name and the number of arguments. `nil` stands for what is not known."
  @type call :: {module() | nil, atom() | nil, arity() | nil}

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
  defp calls(program, {side, module, _, _} = function) do
    Program.remember(program, {:late, function}, fn ->
      context = %{
        program: program,
        side: side,
        module: module,
        library?: not Program.own?(program, module)
      }

      code =
        for {_, _, guards, body} <- Program.clauses(program, function) || [], do: [guards, body]

      {_, late} = Macro.prewalk(code, [], &{&1, without_name(&1, context) ++ &2})

      named =
        for {_, _, _} = call <- Calls.of(program, function) || [], call not in @structs, do: call

      late = late ++ dynamic(program, function, context)
      {named, if(late == [], do: [], else: targets(program, module, late))}
    end)
  end

  # When it is known here which struct is meant, it is among the named calls. That would be forgotten inside of `Kernel.struct/2`.
  defp without_name({{:., _, [Kernel, name]}, _, [module | _] = arguments}, _)
       when {Kernel, name, length(arguments)} in @structs,
       do: if(is_atom(module) or struct?(module), do: [], else: @defaults)

  defp without_name({:&, _, [{:/, _, [{{:., _, [Kernel, name]}, _, _}, arity]}]}, _)
       when {Kernel, name, arity} in @structs,
       do: @defaults

  # What a library does with `apply/3` happens in the outside world: it writes to a log, or starts a process.
  defp without_name({{:., _, [:erlang, :apply]}, _, [module, name, arguments]}, %{library?: false}),
       do: [{known(module), known(name), if(proper?(arguments), do: length(arguments))}]

  defp without_name(_, _), do: []

  # A value that is a struct already has its fields.
  defp struct?({:%, _, [_, _]}), do: true
  defp struct?(_), do: false

  defp known(name), do: if(is_atom(name), do: name)

  # In code, the last element of a list with a tail is a call of `|`.
  defp proper?(arguments), do: is_list(arguments) and not match?({:|, _, _}, List.last(arguments))

  defp dynamic(program, function, %{library?: library?}) do
    case Calls.unknown(program, function) do
      :any -> if library?, do: [], else: [{nil, nil, nil}]
      names -> for {name, arity} <- names, do: {nil, name, arity}
    end
  end

  defp targets(program, caller, late) do
    protocol = if protocol?(program, caller), do: caller

    for {{name, arity}, modules} <- public(program),
        module <- modules,
        Enum.any?(late, &fits?(&1, {module, name, arity})),
        protocol == nil or implements?(module, protocol),
        do: {module, name, arity}
  end

  defp fits?({module, name, arity}, {a_module, a_name, an_arity}),
    do: module in [nil, a_module] and name in [nil, a_name] and arity in [nil, an_arity]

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
            name not in @about_modules and not macro?(name),
            uniq: true,
            do: {name, module}

      Enum.group_by(pairs, &elem(&1, 0), &elem(&1, 1))
    end)
  end

  # The compiler calls these.
  defp macro?({name, _}), do: String.starts_with?(Atom.to_string(name), "MACRO-")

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
