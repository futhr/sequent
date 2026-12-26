defmodule Sequent.Shapes do
  @moduledoc """
  Guesses what arguments a function expects, from its own code.

  Many functions have no `@spec`, private ones above all. Random values of any type would nearly always hit the last
  clause, or none. So this looks at the patterns and guards of the clauses, and at what the body does with a variable: a
  `case` over it, a field that is read from it, a key that is asked for.

  The result is used for random inputs only. A wrong guess costs a test run, never an answer.
  """

  alias Sequent.Program
  alias Sequent.Reader
  alias Sequent.Types.Form

  @any {:form, :any}
  @guards %{
    is_integer: {:integer, nil, nil},
    is_number: {:integer, nil, nil},
    is_float: :float,
    is_atom: :atom,
    is_binary: {:bits, 0, 8},
    is_bitstring: {:bits, 0, 1},
    is_map: :map,
    is_tuple: :tuple,
    is_pid: :pid,
    is_function: {:function, nil, nil}
  }
  @comparisons [:<, :>, :"=<", :>=, :+, :-, :*, :div, :rem]

  @doc """
  One type for all arguments together: a tuple with an element for each.

      iex> alias Sequent.{Generate, Program, Shapes}
      iex> program = Program.new()
      iex> shape = Shapes.of(program, [{:new, Keyword, :fetch, 2}])
      iex> {:ok, values} = Generate.values(program, [shape], count: 100)
      iex> Enum.any?(values, fn [{keywords, key}] -> is_list(keywords) and is_atom(key) end)
      true
  """
  @spec of(Program.t(), [Program.function_id()]) :: Form.typed()
  def of(program, [{_, _, _, arity} | _] = functions) do
    clauses = Enum.flat_map(functions, &(Program.clauses(program, &1) || []))
    shapes = clauses |> Enum.map(&clause/1) |> Enum.uniq()
    # Anything at all is tried too, about as often as one clause.
    {:form, {:union, [tuple(List.duplicate(@any, arity)) | shapes]}}
  end

  defp clause({_, patterns, guards, body}) do
    hints = %{} |> guards(guards) |> body(body)
    tuple(Enum.map(patterns, &pattern(&1, hints)))
  end

  defp tuple(types), do: {:form, {:tuple, types}}

  # -- Patterns ----------------------------------------------------------------------------------

  defp pattern({:when, _, parts}, hints), do: parts |> hd() |> pattern(hints)

  defp pattern({:=, _, [left, right]}, hints) do
    if variable?(left), do: pattern(right, hints), else: pattern(left, hints)
  end

  defp pattern({:{}, _, elements}, hints), do: tuple(Enum.map(elements, &pattern(&1, hints)))
  defp pattern({:%{}, _, pairs}, hints), do: map(pairs, hints)

  defp pattern({:%, _, [struct, {:%{}, _, pairs}]}, hints) do
    name = if is_atom(struct), do: [{:__struct__, struct}], else: []
    map(name ++ pairs, hints)
  end

  defp pattern({:<<>>, _, _}, _), do: {:form, {:bits, 0, 8}}

  defp pattern({name, _, context} = variable, hints) when is_atom(name) and is_atom(context) do
    case hints[Reader.variable(variable)] do
      nil -> @any
      found -> {:form, {:union, Enum.uniq(found)}}
    end
  end

  defp pattern({left, right}, hints), do: tuple([pattern(left, hints), pattern(right, hints)])
  defp pattern([], _), do: {:form, {:literal, []}}

  defp pattern([_ | _] = list, hints) do
    elements =
      Enum.map(list, fn
        {:|, _, [head, _]} -> pattern(head, hints)
        element -> pattern(element, hints)
      end)

    {:form, {:list, {:form, {:union, Enum.uniq(elements)}}, true}}
  end

  defp pattern(literal, _) when is_atom(literal) or is_number(literal) or is_binary(literal),
    do: {:form, {:literal, literal}}

  defp pattern(_, _), do: @any

  defp map(pairs, hints) do
    named = for {key, value} <- pairs, literal?(key), do: {key, pattern(value, hints), :required}
    {:form, {:map, named, []}}
  end

  defp literal?(term), do: is_atom(term) or is_number(term) or is_binary(term)
  defp variable?({name, _, context}), do: is_atom(name) and is_atom(context)
  defp variable?(_), do: false

  # -- What is done with a variable --------------------------------------------------------------

  defp guards(hints, guards), do: guards |> Macro.prewalk(hints, &{&1, guard(&1, &2)}) |> elem(1)
  defp body(hints, body), do: body |> Macro.prewalk(hints, &{&1, usage(&1, &2)}) |> elem(1)

  defp guard({{:., _, [:erlang, :is_list]}, _, [x]}, hints),
    do: hint(hints, x, {:list, @any, false})

  defp guard({{:., _, [:erlang, name]}, _, [x | _]}, hints) when is_map_key(@guards, name),
    do: hint(hints, x, @guards[name])

  defp guard({{:., _, [:erlang, name]}, _, [a, b]}, hints) when name in @comparisons do
    hints |> hint(a, {:integer, nil, nil}) |> hint(b, {:integer, nil, nil})
  end

  # `x == :a`, and `x in [:a, :b]` after expansion.
  defp guard({{:., _, [:erlang, name]}, _, [x, literal]}, hints) when name in [:"=:=", :==] do
    if literal?(literal), do: hint(hints, x, {:literal, literal}), else: hints
  end

  defp guard(_, hints), do: hints

  defp usage({:case, _, [x, [do: clauses]]}, hints) do
    Enum.reduce(clauses, hints, fn {:->, _, [[pattern], _]}, hints ->
      case pattern(pattern, %{}) do
        {:form, :any} -> hints
        {:form, form} -> hint(hints, x, form)
      end
    end)
  end

  defp usage({{:., _, [x, field]}, meta, []}, hints) when is_atom(field) do
    if meta[:no_parens], do: hint(hints, x, {:map, [{field, @any, :required}], []}), else: hints
  end

  defp usage({{:., _, [module, name]}, _, [x, key | _]}, hints)
       when module in [Map, Access] and name in [:get, :fetch, :fetch!, :has_key?] do
    if literal?(key), do: hint(hints, x, {:map, [{key, @any, :optional}], []}), else: hints
  end

  defp usage({{:., _, [module, _]}, _, [x | _]}, hints) when module == Enum,
    do: hint(hints, x, {:list, @any, false})

  defp usage({{:., _, [module, _]}, _, [x | _]}, hints) when module == String,
    do: hint(hints, x, {:bits, 0, 8})

  defp usage({:<-, _, [_, x]}, hints), do: hint(hints, x, {:list, @any, false})
  defp usage(node, hints), do: guard(node, hints)

  defp hint(hints, variable, form) do
    if variable?(variable),
      do: Map.update(hints, Reader.variable(variable), [{:form, form}], &[{:form, form} | &1]),
      else: hints
  end
end
