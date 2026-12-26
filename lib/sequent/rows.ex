defmodule Sequent.Rows do
  @moduledoc """
  Takes a module apart into rows, one for each thing that an answer can depend on, with a digest of each.

  Two rows have the same digest when they differ in nothing but positions. The lines are kept beside it, in the order in which
  they stand in the code. So a function that was only moved is recognised, and it is known where each line of it went.
  """

  alias Sequent.Contract
  alias Sequent.Reader
  alias Sequent.Reads

  @typedoc """
  A digest, the lines, and the names of modules that are mentioned.
  """
  @type row :: {digest :: binary(), lines :: [non_neg_integer()], names :: [module()]}

  @type t :: %{{Reads.kind(), Reader.name() | nil} => row()}

  # Where something stands. Nothing that Sequent finds out depends on these, apart from the line that it names.
  @positions [
    :line,
    :column,
    :keep,
    :file,
    :closing,
    :do,
    :end,
    :end_of_expression,
    :last,
    :newlines
  ]

  @doc """
  The rows of a module.

      iex> {:ok, module} = Sequent.Reader.module(Keyword)
      iex> {_, [first | _], names} = Sequent.Rows.of(module)[{:clauses, {:pop, 3}}]
      iex> {is_integer(first), names}
      {true, []}
  """
  @spec of(Reader.t()) :: t()
  def of(read) do
    {kept, functions} =
      Enum.split_with(read.clauses, fn {{name, _}, _} -> Contract.kept?(name) end)

    contracts =
      kept
      |> Enum.group_by(fn {{name, _}, _} -> Contract.subject(name) end)
      |> Enum.map(fn {subject, kept} ->
        written = for {name, clauses} <- Enum.sort(kept), do: {name, nodes(clauses)}
        {{:contracts, subject}, row(written)}
      end)

    functions =
      for {name, clauses} <- functions ++ kept, do: {{:clauses, name}, row(nodes(clauses))}

    specs = for {name, spec} <- read.specs, do: {{:spec, name}, spec |> signatures() |> row()}
    types = for {name, type} <- read.types, do: {{:type, name}, type |> type() |> row()}
    public = for name <- read.exports, do: {{:public, name}, {"", [], []}}

    [contracts, functions, specs, types, public, [{{:file, nil}, row(read.file)}]]
    |> Enum.concat()
    |> Map.new()
  end

  defp nodes(clauses) do
    for {meta, arguments, guards, body} <- clauses, do: {:clause, meta, [arguments, guards, body]}
  end

  defp signatures(spec) do
    for {arguments, result, variables} <- spec do
      variables =
        Map.new(variables, fn {name, type} -> {name, Reader.without_positions(type)} end)

      {{Reader.without_positions(arguments), Reader.without_positions(result)}, variables}
    end
  end

  defp type({type, parameters, kind}), do: {{Reader.without_positions(type), kind}, parameters}

  defp row(term) do
    {term, found} = plain(term, %{lines: [], counters: %{}, names: %{}})
    digest = :crypto.hash(:sha256, :erlang.term_to_binary(term, [:deterministic]))

    {binary_part(digest, 0, 16), Enum.reverse(found.lines),
     found.names |> Map.keys() |> Enum.sort()}
  end

  # A node of the code is the only tuple with three elements and a list in the middle. A tuple that the code makes has a node of
  # its own.
  defp plain({form, meta, arguments}, found) when is_list(meta) do
    {form, found} = plain(form, found)
    {meta, found} = meta(meta, found)
    {arguments, found} = plain(arguments, found)
    {{form, meta, arguments}, found}
  end

  defp plain([head | tail], found) do
    {head, found} = plain(head, found)
    {tail, found} = plain(tail, found)
    {[head | tail], found}
  end

  defp plain(tuple, found) when is_tuple(tuple) do
    {elements, found} = tuple |> Tuple.to_list() |> plain(found)
    {List.to_tuple(elements), found}
  end

  defp plain(atom, found) when is_atom(atom) do
    case Atom.to_string(atom) do
      "Elixir." <> _ -> {atom, put_in(found.names[atom], true)}
      _ -> {atom, found}
    end
  end

  defp plain(map, found) when is_map(map) do
    {_, found} = map |> :maps.to_list() |> plain(found)
    {map, found}
  end

  defp plain(other, found), do: {other, found}

  defp meta(meta, found) do
    Enum.flat_map_reduce(meta, found, fn
      {:line, line}, found when is_integer(line) ->
        {[], %{found | lines: [line | found.lines]}}

      # A number that is unique in the module. Other functions decide how large it is.
      {:counter, counter}, found ->
        counters = Map.put_new(found.counters, counter, map_size(found.counters))
        {[counter: counters[counter]], %{found | counters: counters}}

      {key, _}, found when key in @positions ->
        {[], found}

      other, found ->
        {[other], found}
    end)
  end
end
