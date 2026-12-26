defmodule Sequent.Purity.Passed do
  @moduledoc """
  Decides whether a function is pure as long as the functions that it is given are.

      def keep([], _), do: []
      def keep([first | rest], test), do: if(test.(first), do: [first | keep(rest, test)], else: keep(rest, test))

  `keep/2` calls only what arrives in its second argument. So with a pure function there, the whole call is pure.

  Only arguments that have a name in the head are followed. A function that is taken out of a list or a map could be any
  function.
  """

  alias Sequent.Calls
  alias Sequent.Program
  alias Sequent.Purity
  alias Sequent.Reader

  # A function that reaches more than this is not looked at.
  @most_functions 100

  @doc """
  The positions of the arguments that have to be pure functions, or `nil` when that is not enough.
  """
  @spec positions(Program.t(), Program.function_id()) :: [non_neg_integer()] | nil
  def positions(program, {side, module, name, arity}) do
    function = {Program.side_of(program, side, module), module, name, arity}

    Program.remember(program, {:passed, function}, fn ->
      functions = Calls.reachable(program, function)

      if length(functions) <= @most_functions,
        do: settle(program, functions, Map.new(functions, &{&1, []}))[function]
    end)
  end

  # Each function starts with nothing that it needs. What its calls need is added until nothing changes.
  defp settle(program, functions, known) do
    next = Map.new(functions, &{&1, needs(program, &1, known)})
    if next == known, do: known, else: settle(program, functions, next)
  end

  defp needs(program, {side, module, _, _} = function, known) do
    context = %{program: program, side: side, module: module, known: known, names: %{}}

    cond do
      Purity.pure?(program, function) -> []
      clauses = Program.clauses(program, function) -> together(clauses, &clause(&1, context))
      true -> nil
    end
  end

  # Everything has to be pure, so one part that is not decides.
  defp together(parts, fun) do
    needs = Enum.map(parts, fun)
    if nil in needs, do: nil, else: needs |> Enum.concat() |> Enum.uniq() |> Enum.sort()
  end

  defp clause({_, arguments, guards, body}, context) do
    names =
      for {{name, _, scope} = variable, at} <- Enum.with_index(arguments),
          is_atom(name) and is_atom(scope),
          into: %{},
          do: {Reader.variable(variable), at}

    {_, needs} = Macro.prewalk([guards, body], [], &visit(&1, &2, %{context | names: names}))
    together(needs, & &1)
  end

  # A call of a function that is held in a value.
  defp visit({{:., _, [value]}, _, arguments} = node, needs, context) when is_list(arguments) do
    {node, [if(match?({:fn, _, _}, value), do: nil, else: passed(value, context)) | needs]}
  end

  defp visit(node, needs, context) do
    {rest, calls} = Calls.at(node, context)
    {rest, [together(calls, &call(&1, node, context)) | needs]}
  end

  # A function that is passed on is among the arguments, and is looked at there.
  defp call(:function, _, _), do: []

  # Whoever calls a captured function later may give it anything.
  defp call({module, name, arity}, {:&, _, _}, context) do
    if Purity.pure?(context.program, {context.side, module, name, arity}), do: []
  end

  defp call({module, name, arity} = mfa, {_, _, arguments}, context) do
    function = {Program.side_of(context.program, context.side, module), module, name, arity}

    positions =
      if Purity.pure?(context.program, function),
        do: Calls.function_positions(context.program, mfa),
        else: context.known[function]

    if positions, do: together(positions, &passed(Enum.at(arguments, &1), context))
  end

  defp call(_, _, _), do: nil

  # What is needed for this argument to be a pure function. The code of one that is written here is looked at anyway.
  defp passed({form, _, _}, _) when form in [:fn, :&], do: []

  defp passed({name, _, scope} = variable, context) when is_atom(name) and is_atom(scope) do
    with at when at != nil <- context.names[Reader.variable(variable)], do: [at]
  end

  # An order, or a module that says how to compare. `Sequent.Calls` lists the function of that module.
  defp passed(value, _) when is_atom(value), do: []
  defp passed({_, module}, _) when is_atom(module), do: []
  defp passed(_, _), do: nil
end
