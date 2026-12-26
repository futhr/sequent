defmodule Sequent.Candidate do
  @moduledoc """
  Arguments with which something could go wrong, as far as the engine knows.

  Random arguments rarely hit a condition such as `code == 48_213` or `a + b == c`. The engine finds such values by
  calculating. But it knows less than the VM: a call that was not understood can give anything there. So what comes from here
  is only a hint. Nothing follows from it before the real code was run with it.

  The engine speaks of numbered atoms, texts and maps. They are turned back into values of Elixir here. A text of which only the
  length is known gets some letters, and a part that does not fit its type is replaced by one that does.
  """

  alias Sequent.Engine
  alias Sequent.Engine.Reply
  alias Sequent.Engine.Session
  alias Sequent.Generate
  alias Sequent.Problem
  alias Sequent.State
  alias Sequent.Term
  alias Sequent.Types.Form
  alias Sequent.Types.Member
  alias Sequent.Value

  @longest_text 5_000
  # Atoms that the code does not mention.
  @other_atoms [:other, :another, :third, :fourth, :fifth]
  @constructors %{
    "I" => :I,
    "A" => :A,
    "B" => :B,
    "C" => :C,
    "T" => :T,
    "M" => :M,
    "O" => :O,
    "TC" => :TC
  }

  @doc """
  Lists of arguments for which a condition can hold, given what the state knows. The engine is asked up to `count` times.

  `arguments` are the values that stand for them in the state, each with its type.
  """
  @spec find(Session.t(), State.t(), [{Value.t(), Form.typed()}], Term.t(), pos_integer()) ::
          {[[term()]], Session.t()}
  def find(session, state, arguments, condition, count \\ 1),
    do: find(session, state, arguments, [condition], count, [])

  defp find(session, _, _, _, 0, found), do: {finished(found), session}
  defp find(session, _, _, [false | _], _, found), do: {finished(found), session}

  defp find(session, state, arguments, [condition | others], count, found) do
    question = question(state, arguments, condition, others)

    case Engine.values(session, question.text, &more(question, &1)) do
      {{:ok, values}, session} ->
        question = Map.put(question, :values, values)
        found = [arguments(state.program, question, arguments) | found]
        others = [different(question) | others]
        find(session, state, arguments, [condition | others], count - 1, found)

      {:none, session} ->
        {finished(found), session}
    end
  end

  # Where the type says nothing, a list can end in anything. Nobody expects that, so an ordinary list is tried first.
  defp finished(found) do
    for {:ok, arguments} <- Enum.reverse(found),
        arguments <- [Enum.map(arguments, &ordinary/1), arguments],
        uniq: true,
        do: arguments
  end

  defp ordinary([_ | _] = list), do: list |> proper() |> Enum.map(&ordinary/1)

  defp ordinary(tuple) when is_tuple(tuple),
    do: tuple |> Tuple.to_list() |> Enum.map(&ordinary/1) |> List.to_tuple()

  defp ordinary(map) when is_map(map) and not is_struct(map),
    do: Map.new(map, fn {key, value} -> {key, ordinary(value)} end)

  defp ordinary(value), do: value

  # -- What is asked -----------------------------------------------------------------------------

  defp question(state, arguments, condition, others) do
    problem = Problem.holds(state, Term.negate(condition), assuming: others, example: true)
    text = IO.iodata_to_binary(problem.text)
    joined = {:text, :Int}
    symbols = for {{name, sort, _}, symbol} <- state.functions, {name, sort} == joined, do: symbol

    %{
      text: text,
      # What the question does not mention can be anything.
      terms:
        Enum.map(arguments, fn {value, _} -> if(mentioned?(value.term, text), do: value.term) end),
      joined:
        for(
          term <- calls(Enum.map(state.items, &item/1), symbols, []) |> Enum.uniq(),
          String.contains?(text, print(term)),
          do: term
        ),
      atoms: Map.new(state.atoms, fn {atom, number} -> {number, atom} end),
      literals:
        for(
          {{kind, bytes}, number} <- state.literals,
          kind != :label,
          into: %{},
          do: {number, bytes}
        )
    }
  end

  defp item({:define, _, _, term}), do: term
  defp item({:fact, _, term}), do: term
  defp item(_), do: true

  # The places where texts are joined.
  defp calls(terms, symbols, found) when is_list(terms),
    do: Enum.reduce(terms, found, &calls(&1, symbols, &2))

  defp calls({operator, arguments} = term, symbols, found) when is_list(arguments) do
    found = if operator in symbols, do: [term | found], else: found
    calls(arguments, symbols, found)
  end

  defp calls(_, _, found), do: found

  defp mentioned?({kind, number} = symbol, text) when kind in [:x, :f] and is_integer(number),
    do: String.contains?(text, "(declare-fun #{print(symbol)} ")

  defp mentioned?({_, arguments}, text), do: Enum.all?(arguments, &mentioned?(&1, text))
  defp mentioned?(_, _), do: true

  defp print(term), do: term |> Term.print() |> IO.iodata_to_binary()

  # First the arguments and the joined texts, and then what was found to be in them.
  defp more(question, values) when values == %{} do
    texts = for term <- question.terms, term != nil, do: print(term)

    joined =
      for {_, parts} = term <- question.joined, do: [print(term) | Enum.map(parts, &print/1)]

    [texts | joined] |> Enum.concat() |> Enum.uniq()
  end

  defp more(question, values) do
    values
    |> Map.values()
    |> Enum.flat_map(&unknown(&1, question.literals))
    |> Enum.uniq()
    |> Enum.reject(&is_map_key(values, &1))
  end

  defp unknown(["M", number], _), do: [content(number)]

  defp unknown(["B", number], literals) when not is_map_key(literals, number),
    do: [length(number, :text)]

  defp unknown(["O", number], literals) when not is_map_key(literals, number), do: [kind(number)]
  defp unknown([_ | _] = values, literals), do: Enum.flat_map(values, &unknown(&1, literals))
  defp unknown(_, _), do: []

  defp content(number), do: IO.iodata_to_binary(["(cont ", Reply.print(number), ")"])
  defp length(number, :text), do: IO.iodata_to_binary(["(blen ", Reply.print(number), ")"])
  defp kind(number), do: IO.iodata_to_binary(["(kind ", Reply.print(number), ")"])

  # The next values have to differ from these.
  defp different(question) do
    same =
      for term <- question.terms, term != nil do
        {:=, [term, question.values |> Map.fetch!(print(term)) |> term()]}
      end

    Term.negate(Term.all(same))
  catch
    {:sequent, :other_value} -> false
  end

  defp term(number) when is_integer(number), do: number
  defp term("N"), do: :N
  defp term("TN"), do: :TN

  defp term([name | arguments]) when is_map_key(@constructors, name),
    do: {@constructors[name], Enum.map(arguments, &term/1)}

  defp term(_), do: throw({:sequent, :other_value})

  # -- Values of Elixir --------------------------------------------------------------------------

  defp arguments(program, question, arguments) do
    fitting =
      for {{_, type}, term} <- Enum.zip(arguments, question.terms) do
        if term,
          do: fitting(program, value(question, Map.fetch!(question.values, print(term))), type),
          else: some(program, type)
      end

    {:ok, fitting}
  catch
    {:sequent, :no_value} -> :error
  end

  # `around` has the maps and texts around a value. For the engine a map can contain itself, and there is no such value.
  defp value(question, value, around \\ [])
  defp value(_, "N", _), do: []
  defp value(_, ["I", number], _), do: number

  defp value(question, ["A", number], _),
    do: Map.get_lazy(question.atoms, number, fn -> other_atom(number) end)

  defp value(question, ["C", head, tail], around),
    do: [value(question, head, around) | value(question, tail, around)]

  defp value(question, ["T", elements], around),
    do: question |> elements(elements, around) |> List.to_tuple()

  defp value(question, ["M", number], around),
    do: pairs(question, Map.get(question.values, content(number)), inside(around, {:map, number}))

  defp value(question, ["B", number], around), do: text(question, number, around)

  defp value(question, ["O", number], _) do
    case question do
      %{literals: %{^number => bytes}} -> :erlang.binary_to_term(bytes)
      %{values: values} -> other(Map.get(values, kind(number)), number)
    end
  end

  defp value(_, _, _), do: throw({:sequent, :no_value})

  defp inside(around, one) do
    if one in around, do: throw({:sequent, :no_value})
    [one | around]
  end

  defp other_atom(number), do: Enum.at(@other_atoms, rem(abs(number), length(@other_atoms)))

  # A float, a bitstring, or something for which the type has to say what it is.
  defp other(0, number), do: number + 0.5
  defp other(5, _), do: <<1::1>>
  defp other(_, _), do: :other

  defp elements(_, "TN", _), do: []

  defp elements(question, ["TC", first, rest], around),
    do: [value(question, first, around) | elements(question, rest, around)]

  defp elements(_, _, _), do: throw({:sequent, :no_value})

  # A key that was not written says nothing. In the engine, all other keys can have the same value.
  defp pairs(question, ["store", map, key, content], around) do
    map = pairs(question, map, around)
    key = value(question, key, around)

    case content do
      ["some", content] -> Map.put(map, key, value(question, content, around))
      _ -> Map.delete(map, key)
    end
  end

  defp pairs(_, _, _), do: %{}

  # A joined text is made of its parts, and any other has only a length. Different ones get different letters.
  defp text(question, number, around) do
    case question do
      %{literals: %{^number => bytes}} ->
        :erlang.binary_to_term(bytes)

      %{values: values} ->
        case Enum.find(question.joined, &(values[print(&1)] == number)) do
          {_, parts} ->
            Enum.map_join(
              parts,
              &part(question, values[print(&1)], inside(around, {:text, number}))
            )

          nil ->
            letters(number, Map.get(values, length(number, :text), 0))
        end
    end
  end

  defp part(question, ["B", number], around), do: text(question, number, around)
  defp part(_, _, _), do: throw({:sequent, :no_value})

  defp letters(number, length) when is_integer(length) and length in 0..@longest_text,
    do: String.duplicate(<<?a + rem(abs(number), 26)>>, length)

  defp letters(_, _), do: throw({:sequent, :no_value})

  # -- Values that fit ---------------------------------------------------------------------------

  # The engine does not know the type of parts that the code never looks at, such as the end of a long list.
  defp fitting(program, value, type) do
    {value, _} = nearest(program, value, type)
    value
  end

  # The value with as few changes as needed, and how much was given up for them.
  defp nearest(program, value, type) do
    cond do
      Member.of?(program, value, type) == true and Generate.possible?(value) -> {value, 0}
      Generate.known?(type) -> {some(program, type), size(value)}
      true -> program |> Form.of(type) |> changed(program, value, type)
    end
  end

  defp changed({:union, types}, program, value, _),
    do: types |> Enum.map(&nearest(program, value, &1)) |> Enum.min_by(&elem(&1, 1))

  defp changed({:partly, _, _, narrower}, program, value, _),
    do: nearest(program, value, narrower)

  defp changed({:list, element, _}, program, [_ | _] = value, _) do
    value |> proper() |> Enum.map_reduce(0, &counted(nearest(program, &1, element), &2))
  end

  defp changed({:cell, head, tail}, program, [first | rest], _) do
    {first, one} = nearest(program, first, head)
    {rest, other} = nearest(program, rest, tail)
    {[first | rest], one + other}
  end

  defp changed({:tuple, types}, program, value, _) when tuple_size(value) == length(types) do
    {values, changes} =
      value
      |> Tuple.to_list()
      |> Enum.zip(types)
      |> Enum.map_reduce(0, fn {value, type}, sum ->
        counted(nearest(program, value, type), sum)
      end)

    {List.to_tuple(values), changes}
  end

  defp changed({:map, named, others}, program, value, _) when is_map(value) do
    names = Enum.map(named, &elem(&1, 0))

    {fields, sum} =
      Enum.flat_map_reduce(named, 0, fn {key, type, needed}, sum ->
        case {value, needed} do
          {%{^key => value}, _} ->
            {value, sum} = counted(nearest(program, value, type), sum)
            {[{key, value}], sum}

          {_, :required} ->
            {[{key, some(program, type)}], sum + 1}

          _ ->
            {[], sum}
        end
      end)

    # A list, because a value can be a struct, and those cannot be walked.
    rest = value |> Map.drop(names) |> Map.to_list()

    kept =
      for {key, value} <- rest,
          {_, type} <-
            Enum.take(Enum.filter(others, &(Member.of?(program, key, elem(&1, 0)) == true)), 1),
          do: {key, fitting(program, value, type)}

    {Map.new(fields ++ kept), sum + size(rest) - size(kept)}
  end

  defp changed(_, program, value, type), do: {some(program, type), size(value)}

  # The number of values in a value. That is what it costs to give it up.
  defp size([head | tail]), do: size(head) + size(tail)
  defp size(value) when is_tuple(value), do: value |> Tuple.to_list() |> size()
  defp size(value) when is_map(value), do: value |> Map.to_list() |> size()
  defp size(_), do: 1

  defp counted({value, changes}, sum), do: {value, sum + changes}

  defp proper([head | tail]), do: [head | proper(tail)]
  defp proper(_), do: []

  defp some(program, type) do
    case Generate.values(program, [type], count: 1) do
      {:ok, [[value]]} -> value
      _ -> throw({:sequent, :no_value})
    end
  end
end
