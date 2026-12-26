defmodule Sequent.Kept do
  @moduledoc """
  Gives the answers of an earlier run where nothing can have changed, and has the others found.

  This happens twice. First for whole modules: `Sequent.Index` knows what a module can reach, and when all of that is the
  same, so are its answers. Then for single functions in the modules that are left. There, everything that was read for an
  answer is noted, see `Sequent.Reads`, and compared with what is there now.

  A function that was only moved is the same function. The lines in its answers are then corrected. If they cannot be told
  apart, because two of them became one, the function is looked at again.

  An answer with the verdict `:aborted` is never kept, because it says nothing about the code. The same goes for one that could have
  been better if an engine had not been stopped by the clock.
  """

  alias Sequent.Answer
  alias Sequent.Engine
  alias Sequent.Engine.Session
  alias Sequent.Index
  alias Sequent.Program
  alias Sequent.Purity
  alias Sequent.Reads
  alias Sequent.Store

  @typedoc "What a check found out about each of some modules."
  @type found :: %{module() => list()}

  @doc """
  What is known about some modules. `question` says what was asked, with every option that can change an answer.

  `ask` gets the modules about which nothing is known, all at once, and answers for each of them. It is not called when there
  are none. `known` is called before that with what is known.
  """
  @spec run(Index.t(), Store.t() | nil, {term(), [module()]}, (found() -> term()), ([module()] ->
                                                                                      {:ok,
                                                                                       found()}
                                                                                      | error)) ::
          {:ok, found()} | error
        when error: {:error, term()}
  def run(index, store, {question, modules}, known, ask) do
    keys = Map.new(modules, &{&1, Index.key(index, &1, question)})

    kept =
      for {module, key} <- keys,
          {:ok, found} <- [Store.fetch_term(store, key)],
          into: %{},
          do: {module, found}

    known.(kept)

    with [_ | _] = missing <- Enum.reject(modules, &is_map_key(kept, &1)),
         before = Store.disturbed(store),
         {:ok, found} <- ask.(missing) do
      for {module, found} <- found, do: keep(store, keys[module], found, before)
      {:ok, Map.merge(kept, found)}
    else
      [] -> {:ok, kept}
      {:error, _} = error -> error
    end
  end

  @doc """
  The same for a question about everything at once. `question` has to hold all that the answers depend on.
  """
  @spec all(Store.t() | nil, term(), (-> {:ok, [result]} | error)) :: {:ok, [result]} | error
        when result: term(), error: {:error, term()}
  def all(store, question, ask) do
    key = Store.key(:erlang.term_to_binary({:all, question}))

    with :error <- Store.fetch_term(store, key),
         before = Store.disturbed(store),
         {:ok, answers} <- ask.() do
      keep(store, key, answers, before)
      {:ok, answers}
    end
  end

  defp keep(store, key, found, before) do
    if final?(found, Store.disturbed(store) > before), do: Store.put_term(store, key, found)
  end

  # A proof and a real failure stay what they are, however they were found.
  defp final?(found, disturbed?) when is_list(found) do
    Enum.all?(found, fn
      %Answer{verdict: verdict} when verdict in [:proved, :refuted] -> true
      %Answer{verdict: :aborted} -> false
      _ -> not disturbed?
    end)
  end

  defp final?(_, disturbed?), do: not disturbed?

  # -- One function at a time --------------------------------------------------------------------

  @typedoc """
  What to do with functions about which nothing is known. `before` gets them all at once, and `ask` finds out about one of
  them. `known` gets each result that is known.
  """
  @type work(item, result) :: %{
          before: ([item] -> term()),
          ask: (item, Session.t() -> {result, Session.t()}),
          known: (result -> term())
        }

  @doc """
  Finds something out about each of some functions, and gives the results in their order.

  `question` says what was asked, with every option that can change a result, apart from `:ensured`. Whether an answer used one of
  those functions is noted. Options are those of `Sequent.Engine.map/3`, and `:ensured`.
  """
  @spec each(Program.t(), {term(), [item]}, keyword(), work(item, result)) ::
          {:ok, [result]} | {:error, term()}
        when item: term(), result: term()
  def each(program, {question, items}, opts, work) do
    keys =
      if program.index && opts[:store],
        do: Map.new(items, &{&1, Index.key(program.index, {question, &1})}),
        else: %{}

    kept =
      for {item, key} <- keys, {:ok, result} <- [find(program, key, opts)], into: %{} do
        work.known.(result)
        {item, result}
      end

    with [_ | _] = missing <- Enum.reject(items, &is_map_key(kept, &1)),
         work.before.(missing),
         {:ok, results} <- Engine.map(missing, opts, &ask(program, keys[&1], opts, work, &1, &2)) do
      found = missing |> Enum.zip(results) |> Map.new() |> Map.merge(kept)
      {:ok, Enum.map(items, &Map.fetch!(found, &1))}
    else
      [] -> {:ok, Enum.map(items, &Map.fetch!(kept, &1))}
      {:error, _} = error -> error
    end
  end

  defp ask(_, nil, _, work, item, session), do: work.ask.(item, session)

  defp ask(program, key, opts, work, item, session) do
    {{result, session}, notes} =
      Reads.collect(fn -> work.ask.(item, Session.calm(session)) end)

    with true <- final?(result, session.disturbed),
         {:ok, reads} <- everything(program, notes) do
      places =
        for {module, line} <- places(result),
            do: {module, line, standing(program, reads, module, line)}

      Store.put_term(opts[:store], key, {reads, digest(program, reads, opts), places, result})
    end

    {result, session}
  end

  defp find(program, key, opts) do
    with {:ok, {reads, digest, places, result}} <- Store.fetch_term(opts[:store], key),
         ^digest <- digest(program, reads, opts),
         {:ok, moved} <- moved(program, places) do
      {:ok, move(result, moved)}
    else
      _ -> :error
    end
  end

  defp digest(program, reads, opts) do
    digests =
      for read <- reads do
        case read do
          {:ensured, function} -> function in Keyword.get(opts, :ensured, [])
          read -> Index.digest(program.index, read)
        end
      end

    Store.key(:erlang.term_to_binary(digests))
  end

  # Everything that stands behind some notes: what was read for remembered results, and once something ran, the functions that
  # can run although no code names them. `:error` when a part of it is not known.
  defp everything(program, notes) do
    with {:ok, seen} <- behind(Map.keys(notes), %{}, &named(program, &1)),
         {:ok, seen} <- if(is_map_key(seen, :ran), do: unnamed(program, seen), else: {:ok, seen}),
         do: {:ok, seen |> Map.keys() |> Enum.filter(&read?/1) |> Enum.sort()}
  end

  defp read?({kind, _}), do: kind == :ensured
  defp read?(note), do: is_tuple(note)

  defp unnamed(program, seen) do
    more = fn
      {:unnamed, {module, name, arity}} ->
        {_, notes} = Reads.collect(fn -> Purity.follow(program, {:new, module, name, arity}) end)
        notes

      {_, _, _} = read ->
        Map.new(Index.unnamed(program.index, read), &{{:unnamed, &1}, true})

      note ->
        named(program, note)
    end

    always = for function <- Index.unnamed(program.index, :always), do: {:unnamed, function}
    behind(always ++ Map.keys(seen), %{}, more)
  end

  defp named(program, {:remembered, key}), do: Program.reads(program, key)
  defp named(_, :unknown), do: nil
  defp named(_, _), do: %{}

  defp behind([], seen, _), do: {:ok, seen}

  defp behind([note | rest], seen, more) when is_map_key(seen, note),
    do: behind(rest, seen, more)

  defp behind([note | rest], seen, more) do
    case more.(note) do
      nil -> :error
      notes -> behind(Map.keys(notes) ++ rest, Map.put(seen, note, true), more)
    end
  end

  # -- Lines -------------------------------------------------------------------------------------

  # The lines that a result names, with their modules.
  defp places(result) do
    {_, places} =
      lines(result, [], fn module, line, places -> {line, [{module, line} | places]} end)

    Enum.uniq(places)
  end

  # Where a line is found in what was read.
  defp standing(program, reads, module, line) do
    for {_, ^module, _} = read <- reads,
        {^line, at} <- program.index |> Index.lines(read) |> Enum.with_index(),
        do: {read, at}
  end

  # Where these lines are now. They have to be as many as before, and in the same order.
  defp moved(program, places) do
    now =
      for {module, line, standing} <- places do
        case standing
             |> Enum.map(fn {read, at} -> program.index |> Index.lines(read) |> Enum.at(at) end)
             |> Enum.uniq() do
          [] when line in [0, nil] -> {{module, line}, line}
          [now] -> {{module, line}, now}
          _ -> {{module, line}, :unclear}
        end
      end

    clear? =
      now
      |> Enum.group_by(fn {{module, _}, _} -> module end)
      |> Enum.all?(fn {_, lines} ->
        lines = for {{_, _}, now} <- Enum.sort(lines), do: now
        :unclear not in lines and lines == lines |> Enum.uniq() |> Enum.sort()
      end)

    if clear?, do: {:ok, Map.new(now)}, else: :error
  end

  defp move(result, moved) do
    {result, _} =
      lines(result, nil, fn module, line, _ -> {Map.fetch!(moved, {module, line}), nil} end)

    result
  end

  # Goes through all lines in a result.
  defp lines(answers, acc, fun) when is_list(answers),
    do: Enum.map_reduce(answers, acc, &lines(&1, &2, fun))

  defp lines(%Answer{claim: {_, {module, _, _}}} = answer, acc, fun) do
    {line, acc} = fun.(module, answer.line, acc)

    {detail, acc} =
      if answer.kind == :wrong_example,
        do: Enum.map_reduce(answer.detail, acc, &fun.(module, &1, &2)),
        else: positions(answer.detail, acc, fun)

    {sites, acc} = positions(answer.sites, acc, fun)
    {unknowns, acc} = positions(answer.unknowns, acc, fun)
    {assumptions, acc} = positions(answer.assumptions, acc, fun)

    {%{
       answer
       | line: line,
         detail: detail,
         sites: sites,
         unknowns: unknowns,
         assumptions: assumptions
     }, acc}
  end

  defp lines(other, acc, _), do: {other, acc}

  defp positions(%{module: module, line: line} = position, acc, fun) do
    {line, acc} = fun.(module, line, acc)
    {%{position | line: line}, acc}
  end

  defp positions(%_{} = struct, acc, _), do: {struct, acc}

  defp positions(map, acc, fun) when is_map(map) do
    {pairs, acc} = map |> Map.to_list() |> positions(acc, fun)
    {Map.new(pairs), acc}
  end

  defp positions([head | tail], acc, fun) do
    {head, acc} = positions(head, acc, fun)
    {tail, acc} = positions(tail, acc, fun)
    {[head | tail], acc}
  end

  defp positions(tuple, acc, fun) when is_tuple(tuple) do
    {elements, acc} = tuple |> Tuple.to_list() |> positions(acc, fun)
    {List.to_tuple(elements), acc}
  end

  defp positions(other, acc, _), do: {other, acc}
end
