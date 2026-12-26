defmodule Sequent.Test.Renamed do
  @moduledoc """
  Writes a module down again with other names and in another order.

  The functions, their types and their variables get new names, and the functions stand in the reverse order. Nothing that
  Sequent says about the code may depend on either.
  """

  @doc """
  The new source code. The first letters of a new name say nothing about the old one, so names also sort in another way.
  `module` is what the module is called now.
  """
  @spec source(String.t(), module()) :: String.t()
  def source(source, module) do
    {:defmodule, meta, [_, [do: body]]} = Code.string_to_quoted!(source)
    parts = parts(body)
    names = MapSet.new(Enum.flat_map(parts, &defined/1))
    parts = parts |> reversed() |> walk(names)
    Macro.to_string({:defmodule, meta, [module, [do: {:__block__, [], parts}]]})
  end

  @doc "The new name of a function, a type or a variable."
  @spec name(atom()) :: atom()
  # credo:disable-for-lines:3 Credo.Check.Warning.UnsafeToAtom
  def name(name),
    do: :"#{<<?a + :erlang.phash2(name, 26), ?a + :erlang.phash2({name}, 26)>>}_#{name}"

  @doc "The old one."
  @spec old_name(atom()) :: String.t()
  def old_name(name), do: name |> Atom.to_string() |> String.replace(~r/^[a-z][a-z]_/, "")

  defp parts({:__block__, _, parts}), do: parts
  defp parts(part), do: [part]

  @functions [:def, :defp, :law, :defmacro, :defmacrop, :defguard]

  defp defined({kind, _, [head | _]}) when kind in @functions, do: [head(head)]

  defp defined({:@, _, [{kind, _, [{:"::", _, [{name, _, _}, _]}]}]})
       when kind in [:type, :typep, :opaque], do: [name]

  defp defined(_), do: []

  defp head({:when, _, [head, _]}), do: head(head)
  defp head({name, _, _}), do: name

  # What belongs to a function stands before it, and its clauses stand together. All else stays in front.
  defp reversed(parts) do
    {front, groups, _} = Enum.reduce(parts, {[], [], []}, &sort/2)
    Enum.reverse(front) ++ Enum.concat(Enum.map(groups, fn {_, group} -> Enum.reverse(group) end))
  end

  defp sort({kind, _, [head | _]} = part, {front, groups, waiting}) when kind in @functions do
    name = {head(head), arity(head)}

    case groups do
      [{^name, group} | rest] -> {front, [{name, [part | waiting ++ group]} | rest], []}
      _ -> {front, [{name, [part | waiting]} | groups], []}
    end
  end

  defp sort({:@, _, [{kind, _, [_]}]} = part, {front, groups, waiting})
       when kind in [:spec, :doc, :requires, :ensures, :decreases, :raises, :example],
       do: {front, groups, [part | waiting]}

  defp sort(part, {front, groups, waiting}), do: {[part | front], groups, waiting}

  defp arity({:when, _, [head, _]}), do: arity(head)
  defp arity({_, _, arguments}) when is_list(arguments), do: length(arguments)
  defp arity(_), do: 0

  # A type is not a place for variables, apart from the names of arguments, which are for the reader.
  defp walk({:@, meta, [{kind, more, content}]}, names)
       when kind in [:spec, :type, :typep, :opaque],
       do: {:@, meta, [{kind, more, types(content, names)}]}

  defp walk({:@, _, [{_, _, nil}]} = attribute, _), do: attribute

  defp walk({:@, meta, [{name, more, content}]}, names),
    do: {:@, meta, [{name, more, walk(content, names)}]}

  defp walk({:<<>>, meta, parts}, names), do: {:<<>>, meta, Enum.map(parts, &segment(&1, names))}

  # In a law, and only there, a name has a type.
  defp walk({:"::", meta, [name, type]}, names),
    do: {:"::", meta, [walk(name, names), types(type, names)]}

  defp walk({:&, meta, [{:/, slash, [{name, more, context}, arity]}]}, names)
       when is_atom(name) and is_atom(context),
       do: {:&, meta, [{:/, slash, [{call(name, names), more, context}, arity]}]}

  defp walk({name, meta, context}, _) when is_atom(name) and is_atom(context),
    do: {variable(name), meta, context}

  defp walk({name, meta, arguments}, names) when is_atom(name) and is_list(arguments),
    do: {call(name, names), meta, walk(arguments, names)}

  defp walk({called, meta, arguments}, names),
    do: {walk(called, names), meta, walk(arguments, names)}

  defp walk({left, right}, names), do: {walk(left, names), walk(right, names)}
  defp walk(list, names) when is_list(list), do: Enum.map(list, &walk(&1, names))
  defp walk(other, _), do: other

  defp segment({:"::", meta, [value, kind]}, names),
    do: {:"::", meta, [walk(value, names), size(kind, names)]}

  defp segment({:<-, meta, [segment, from]}, names),
    do: {:<-, meta, [segment(segment, names), walk(from, names)]}

  defp segment(value, names), do: walk(value, names)

  defp size({:size, meta, [size]}, names), do: {:size, meta, [walk(size, names)]}
  defp size({:-, meta, kinds}, names), do: {:-, meta, Enum.map(kinds, &size(&1, names))}
  defp size(kind, _), do: kind

  defp types({name, meta, arguments}, names) when is_atom(name) and is_list(arguments),
    do: {call(name, names), meta, types(arguments, names)}

  defp types({name, meta, context}, names) when is_atom(name) and is_atom(context),
    do: {call(name, names), meta, context}

  defp types({called, meta, arguments}, names), do: {called, meta, types(arguments, names)}
  defp types({left, right}, names), do: {types(left, names), types(right, names)}
  defp types(list, names) when is_list(list), do: Enum.map(list, &types(&1, names))
  defp types(other, _), do: other

  defp call(name, names), do: if(name in names, do: name(name), else: name)

  defp variable(name) do
    case Atom.to_string(name) do
      "_" <> _ -> name
      _ -> name(name)
    end
  end
end
