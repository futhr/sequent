defmodule Sequent.Types.Generic do
  @moduledoc """
  Specialises a polymorphic typespec for the argument types at a call site.

  `@spec rev([a]) :: [a] when a: var` says that `rev/1` takes a list and gives a list. What most readers take from it is
  more: from a list of integers it makes a list of integers. The same goes for `@spec append(list(), list()) :: list()`.
  Neither says that, and a function could keep such a `@spec` and still add a `0` of its own.

  So this is a claim of its own: the function keeps the `@spec` that has the type at hand in place of the general one. It
  is made when a call needs it, and `Sequent.Specs` settles it like any other `@spec`.

  | `@spec` | Argument | Claim |
  |---------|----------|-------|
  | `rev([a]) :: [a] when a: var` | a list of integers | `rev([integer()]) :: [integer()]` |
  | `append(list(), list()) :: list()` | a list of integers | `append([integer()], [integer()]) :: [integer()]` |
  """

  alias Sequent.Program
  alias Sequent.Reader
  alias Sequent.Types.Form
  alias Sequent.Value

  @typedoc "What stands for each general type."
  @type instance :: [{atom(), Form.typed()}]

  @typedoc "A function with a general `@spec`, together with the types at hand."
  @type id :: {Program.function_id(), instance()}

  # Stands for all places that say "any value". No variable of a `@spec` can have this name.
  @any :"any value"

  @doc "The signatures of a function, or the one for the types at hand."
  @spec signatures(Program.t(), Program.function_id() | id()) :: [Reader.signature()]
  def signatures(program, {{_, _, _, _} = function, instance}) do
    [signature] = Program.signatures(program, function)
    [signature(signature, instance)]
  end

  def signatures(program, function), do: Program.signatures(program, function)

  @doc "The function, with or without types at hand."
  @spec function(Program.function_id() | id()) :: Program.function_id()
  def function({{_, _, _, _} = function, _}), do: function
  def function(function), do: function

  @doc "The signature with these types in place of the general ones."
  @spec signature(Reader.signature(), instance()) :: Reader.signature()
  def signature(signature, instance) do
    {types, result, bounds} = general(signature)

    general =
      for name <- variables([result | types], []), free?(bounds, name), do: {name, {:form, :any}}

    known = Map.merge(Map.new(general), Map.new(instance))

    {types, result,
     Map.merge(bounds, Map.new(known, fn {name, type} -> {name, {:instance, type}} end))}
  end

  @doc """
  The types that a call has in place of the general ones, or `nil` when it has none that would say more about the result.
  """
  @spec instance(Program.t(), Reader.signature(), [Value.t()]) :: instance() | nil
  def instance(program, signature, arguments) do
    {types, result, bounds} = general(signature)

    found =
      for {type, argument} <- Enum.zip(types, arguments),
          {name, element} <- elements(type, argument),
          free?(bounds, name) and useful?(program, element),
          do: {name, Form.shortest(element)}

    found = Enum.uniq_by(found, &elem(&1, 0))
    if Enum.any?(variables([result], []), &List.keymember?(found, &1, 0)), do: Enum.sort(found)
  end

  defp elements({:type, _, kind, [{:var, _, name}]}, argument)
       when kind in [:list, :nonempty_list] do
    case element(argument) do
      nil -> []
      type -> [{name, type}]
    end
  end

  defp elements(_, _), do: []

  defp element(%Value{known: {:list_of, type}}), do: type
  defp element(%Value{known: {:cons, _, tail}}), do: element(tail)
  defp element(_), do: nil

  # A type that was made up while reading holds values of that one question, and means nothing elsewhere.
  defp useful?(program, type) do
    case Form.of(program, type) do
      form when form in [:any, :none] -> false
      {kind, _, _, _} when kind in [:partly, :made] -> false
      {:tuple, types} -> Enum.all?(types, &useful?(program, &1))
      {:list, element, _} -> useful?(program, element)
      {:cell, head, tail} -> useful?(program, head) and useful?(program, tail)
      _ -> true
    end
  end

  @doc "The types at hand, as text."
  @spec text(instance()) :: String.t()
  def text(instance) do
    Enum.map_join(instance, " and ", fn {name, type} ->
      "#{type_text(type)} in place of #{if name == @any, do: "term()", else: name}"
    end)
  end

  @doc """
  A type as it is written in a `@spec`, or in words when nobody wrote it.

      iex> Sequent.Types.Generic.type_text({{:type, 0, :list, [{:type, 0, :term, []}]}, nil})
      "[term()]"
  """
  @spec type_text({term(), term()}) :: String.t()
  def type_text({:form, _}), do: "the type of the elements"

  def type_text({type, _}) do
    {:"::", _, [_, quoted]} = Code.Typespec.type_to_quoted({:t, type, []})
    Macro.to_string(quoted)
  end

  # -- General types -----------------------------------------------------------------------------

  # A variable without a bound, and all places that say "any value" together, are what a call can put a type in for.
  defp general({types, result, bounds}),
    do: {Enum.map(types, &general_type/1), general_type(result), bounds}

  defp general_type({:type, line, name, []}) when name in [:any, :term], do: {:var, line, @any}

  defp general_type({:type, line, kind, []}) when kind in [:list, :nonempty_list],
    do: {:type, line, kind, [{:var, line, @any}]}

  # A function in an argument is given what the call gives it, so its types say nothing about elements.
  defp general_type({:type, _, kind, _} = type) when kind in [:fun, :bounded_fun], do: type

  defp general_type({kind, line, name, arguments})
       when kind in [:type, :user_type] and is_list(arguments),
       do: {kind, line, name, Enum.map(arguments, &general_type/1)}

  defp general_type(type), do: type

  defp variables(types, found) when is_list(types), do: Enum.reduce(types, found, &variables/2)
  defp variables({:var, _, name}, found), do: if(name in found, do: found, else: [name | found])
  defp variables({:type, _, kind, _}, found) when kind in [:fun, :bounded_fun], do: found

  defp variables({_, _, _, arguments}, found) when is_list(arguments),
    do: variables(arguments, found)

  defp variables(_, found), do: found

  defp free?(bounds, name) do
    case bounds do
      %{^name => {:type, _, any, []}} when any in [:any, :term] -> true
      %{^name => _} -> false
      _ -> true
    end
  end
end
