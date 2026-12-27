defmodule Sequent.Calls do
  @moduledoc """
  Finds the functions an expression can call.

  Works on the expanded form that `Sequent.Reader` returns, so aliases, imports and macros are resolved.

  A library function that receives a function also calls it. When that function is written on the spot, its body
  is part of the code and is seen anyway. When it comes from elsewhere, the call is listed as `:function`.
  """

  alias Sequent.Library
  alias Sequent.Program
  alias Sequent.Reader

  @typedoc """
  A call: a named function, or

    * `:function` - a function value, such as an argument that is called;
    * `:dynamic` - a call for which the module or the name is only known when the program runs;
    * `:receive`.
  """
  @type t :: {module(), atom(), arity()} | :function | :dynamic | :receive

  @doc "The calls that a function can make, or `nil` when there is no code for it."
  @spec of(Program.t(), Program.function_id()) :: [t()] | nil
  def of(program, {side, module, name, arity} = function) do
    Program.remember(
      program,
      {:calls, Program.side_of(program, side, module), module, name, arity},
      fn ->
        with clauses when clauses != nil <- Program.clauses(program, function) do
          parts = for {_, arguments, guards, body} <- clauses, do: [arguments, guards, body]
          in_code(program, side, module, parts)
        end
      end
    )
  end

  @doc "Can this function reach itself, through calls that are known?"
  @spec recursive?(Program.t(), Program.function_id()) :: boolean()
  def recursive?(program, {side, module, name, arity}) do
    function = {Program.side_of(program, side, module), module, name, arity}

    Program.remember(program, {:recursive, function}, fn ->
      program |> reach(callees(program, function), %{}) |> is_map_key(function)
    end)
  end

  defp callees(program, {side, _, _, _} = function) do
    for {module, name, arity} <- of(program, function) || [],
        do: {Program.side_of(program, side, module), module, name, arity}
  end

  @doc "All functions that this one can reach through calls that are known, itself included."
  @spec reachable(Program.t(), Program.function_id()) :: [Program.function_id()]
  def reachable(program, function), do: program |> reach([function], %{}) |> Map.keys()

  @doc "The modules that some functions can reach through calls that are known, their own modules included."
  @spec modules(Program.t(), [Program.function_id()]) :: [module()]
  def modules(program, functions),
    do: program |> reach(functions, %{}) |> Map.keys() |> Enum.map(&elem(&1, 1)) |> Enum.uniq()

  defp reach(_, [], seen), do: seen

  defp reach(program, [function | rest], seen) do
    if is_map_key(seen, function),
      do: reach(program, rest, seen),
      else: reach(program, callees(program, function) ++ rest, Map.put(seen, function, true))
  end

  @doc "The calls in a piece of code that stands in `module`."
  @spec in_code(Program.t(), Program.side(), module(), Macro.t()) :: [t()]
  def in_code(program, side, module, code) do
    context = %{program: program, side: side, module: module}
    {_, calls} = Macro.prewalk(code, [], &visit(&1, &2, context))
    Enum.uniq(calls)
  end

  @doc """
  The names of functions that a function calls in a module which is only known when the program runs, or `:any` when such a
  name is not known either.
  """
  @spec unknown(Program.t(), Program.function_id()) :: [Reader.name()] | :any
  def unknown(program, {side, module, _, _} = function) do
    context = %{program: program, side: side, module: module}

    parts =
      for {_, _, guards, body} <- Program.clauses(program, function) || [], do: [guards, body]

    {_, found} =
      Macro.prewalk(parts, [], fn node, found ->
        {inside, calls} = visit(node, [], context)
        {inside, if(:dynamic in calls, do: [name(node) | found], else: found)}
      end)

    if :any in found, do: :any, else: Enum.uniq(found)
  end

  defp name({{:., _, [_, name]}, _, arguments}) when is_atom(name) and name != :apply,
    do: {name, length(arguments)}

  defp name(_), do: :any

  @doc """
  The calls that one node of the code makes, without those inside of it, and what is left to look at. `context` has the
  `:program`, the `:side` and the `:module`.
  """
  @spec at(Macro.t(), map()) :: {Macro.t(), [t()]}
  def at(node, context), do: visit(node, [], context)

  @doc """
  The positions at which a library function takes a function, according to its `@spec`.
  """
  @spec function_positions(Program.t(), mfa()) :: [non_neg_integer()]
  def function_positions(program, {module, name, arity}) do
    if Library.standard?(module) do
      Program.remember(program, {:function_positions, module, name, arity}, fn ->
        for {arguments, _, _} <- Program.signatures(program, {:new, module, name, arity}),
            {type, position} <- Enum.with_index(arguments),
            mentions_function?(type),
            uniq: true,
            do: position
      end)
    else
      []
    end
  end

  @doc "Is there a function in a type, or in one of several types? A type with a name is not looked up."
  @spec mentions_function?(term()) :: boolean()
  def mentions_function?({:type, _, name, _}) when name in [:fun, :function], do: true

  def mentions_function?(type) when is_tuple(type),
    do: type |> Tuple.to_list() |> mentions_function?()

  def mentions_function?(types) when is_list(types), do: Enum.any?(types, &mentions_function?/1)
  def mentions_function?(_), do: false

  defp visit({:receive, _, [_ | _]} = node, calls, _), do: {node, [:receive | calls]}

  defp visit({:&, _, [{:/, _, [{{:., _, [module, name]}, _, _}, arity]}]}, calls, _)
       when is_atom(module) and is_integer(arity) do
    {nil, [{module, name, arity} | calls]}
  end

  defp visit({:&, _, [{:/, _, [{name, _, variable}, arity]}]}, calls, context)
       when is_atom(name) and is_atom(variable) do
    {nil, [{context.module, name, arity} | calls]}
  end

  # Building a struct from a list asks its module for the defaults. `raise "text"` does this in `exception/1`.
  defp visit({{:., _, [Kernel, name]}, _, [struct | _]} = node, calls, _)
       when name in [:struct, :struct!] and is_atom(struct) do
    {node, [{struct, :__struct__, 0}, {struct, :__struct__, 1} | calls]}
  end

  defp visit({{:., _, [module, name]}, _, arguments} = node, calls, context)
       when is_atom(module) and is_atom(name) and is_list(arguments) do
    function = {module, name, length(arguments)}
    calls = [function | passed_functions(context, function, arguments)] ++ calls
    {if(Library.only_matches?(function), do: without_expressions(node), else: node), calls}
  end

  # `value.name` without parentheses reads a field. With a module in `value` it is a call.
  defp visit({{:., _, [_, name]}, meta, []} = node, calls, _) when is_atom(name) do
    {node, if(meta[:no_parens], do: calls, else: [:dynamic | calls])}
  end

  # `then(value, fn x -> ... end)` calls the function on the spot. Its body is a part of the code and is seen anyway.
  defp visit({{:., _, [{form, _, _}]}, _, arguments} = node, calls, _)
       when form in [:fn, :&] and is_list(arguments),
       do: {node, calls}

  defp visit({{:., _, [_]}, _, arguments} = node, calls, _) when is_list(arguments) do
    {node, [:function | calls]}
  end

  defp visit({{:., _, _}, _, arguments} = node, calls, _) when is_list(arguments) do
    {node, [:dynamic | calls]}
  end

  defp visit({:super, meta, arguments} = node, calls, context) when is_list(arguments) do
    case meta[:super] do
      {_, name} -> {node, [{context.module, name, length(arguments)} | calls]}
      _ -> {node, [:dynamic | calls]}
    end
  end

  # Building a struct reads the defaults of its module.
  defp visit({:%, _, [struct, _]} = node, calls, _) when is_atom(struct) do
    {node, [{struct, :__struct__, 0} | calls]}
  end

  defp visit({name, _, arguments} = node, calls, context)
       when is_atom(name) and is_list(arguments) do
    %{program: program, side: side, module: module} = context

    if Program.defined?(program, {side, module, name, length(arguments)}) do
      {node, [{module, name, length(arguments)} | calls]}
    else
      {node, calls}
    end
  end

  defp visit(node, calls, _), do: {node, calls}

  # An expression in the code is made anew each time, by `:re.import/1`. Where only what it matches counts, nobody can tell.
  defp without_expressions({call, meta, arguments}) do
    arguments =
      Enum.map(arguments, fn
        {:%{}, _, [_ | _] = fields} = map -> if {:__struct__, Regex} in fields, do: nil, else: map
        other -> other
      end)

    {call, meta, arguments}
  end

  defp passed_functions(context, function, arguments) do
    context.program
    |> function_positions(function)
    |> Enum.flat_map(&passed_function(Enum.at(arguments, &1)))
  end

  defp passed_function({form, _, _}) when form in [:fn, :&], do: []
  defp passed_function(order) when order in [:asc, :desc, nil, true, false], do: []
  # A module that says how to compare, as in `Enum.sort(dates, Date)`.
  defp passed_function(module) when is_atom(module), do: [{module, :compare, 2}]
  defp passed_function({order, module}) when is_atom(order), do: passed_function(module)
  defp passed_function(_), do: [:function]
end
