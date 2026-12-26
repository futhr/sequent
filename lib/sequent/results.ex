defmodule Sequent.Results do
  @moduledoc """
  What a function can give back, as its code shows at first sight, and where callers have no clause for that.

  This reads the last expressions of a function. It goes through `case`, `with` and the like, and follows the calls that
  stand at the end. So `{:error, :late}` is found although it comes from a function further down. Nothing here asks *when* a
  result is given. `Sequent.Unhandled` does that afterwards, for the few places that are left.

  A result is a pattern: what is known about it is written out, and the rest is `_`. Whether a clause takes it is one of
  three: yes, no, or it depends. Only a clear "no" from every clause counts as a missing one.

  For functions of Elixir and Erlang, and where a part of the code is not understood, the `@spec` says what else can come
  back. That is weaker, and marked as such.
  """

  alias Sequent.Program
  alias Sequent.Reader
  alias Sequent.Reads
  alias Sequent.Results.Shape
  alias Sequent.Types.Form

  @typedoc """
  One result: a pattern for it, and where it is made. `by` is the source:

    * `:code` - the code returns it;
    * `:spec` - only the `@spec` says so, and there is a part of the code that is not understood;
    * `:only_spec` - only the `@spec` says so, and the code shows nothing of the kind.
  """
  @type result :: %{
          shape: Macro.t(),
          by: :code | :spec | :only_spec,
          from: mfa() | nil,
          line: non_neg_integer()
        }

  @typedoc """
  A place where the result of a call is looked at. `missing` has the results that no clause takes, and `lost` each `{:error, _}`
  that only a last `_ ->` takes, which then gives something that is no error. `aside?` says that it is inside of an anonymous
  function, a comprehension or a `receive`.
  """
  @type look :: %{
          form: :case | :with,
          line: non_neg_integer(),
          aside?: boolean(),
          missing: [result()],
          lost: [result()]
        }

  @unknown {:_, [], nil}
  # Beyond this, the results of one expression, and the ways to combine the elements of one tuple, count as unknown.
  @most 40
  @most_combined 8
  @deepest_type 3

  @doc """
  The results of a function.

      iex> program = Sequent.Program.new()
      iex> results = Sequent.Results.of(program, {:new, Keyword, :fetch, 2})
      iex> Enum.map(results, &Macro.to_string(&1.shape))
      ["{:ok, _}", ":error"]
  """
  @spec of(Program.t(), Program.function_id()) :: [result()]
  def of(program, function) do
    {%{results: results}, _} = function(%{program: program, seen: %{}}, function)
    results
  end

  @doc "The places in a function where something is missing or lost."
  @spec looks(Program.t(), Program.function_id()) :: [look()]
  def looks(program, function) do
    {%{looks: looks}, _} = function(%{program: program, seen: %{}}, function)
    looks
  end

  # -- Functions ---------------------------------------------------------------------------------

  # A function that calls itself, also through others, adds nothing new by that. `waits` has the functions that were still being
  # read when one below them called them. Until those are done, a result is not complete, and it is not remembered for others.
  defp function(%{program: program, seen: seen}, {side, module, name, arity}) do
    function = {Program.side_of(program, side, module), module, name, arity}

    case seen do
      %{^function => :reading} -> {%{results: [], looks: [], waits: [function]}, seen}
      %{^function => found} -> {found, seen}
      _ -> remembered(program, function, seen)
    end
  end

  defp remembered(program, function, seen) do
    key = {:results, function}

    case Program.recall(program, key) do
      {:ok, found} ->
        {found, seen}

      :error ->
        seen = Map.put(seen, function, :reading)
        {{found, seen}, reads} = Reads.collect(fn -> read(program, function, seen) end)

        if found.waits == [] do
          Program.put(program, key, found, reads)
          Reads.note({:remembered, key})
        else
          Enum.each(Map.keys(reads), &Reads.note/1)
        end

        {found, Map.put(seen, function, found)}
    end
  end

  defp read(program, {side, module, name, arity} = function, seen) do
    declared = declared(program, function)

    # Outside of the project the `@spec` is enough. Without one, there is often another function behind this one.
    clauses =
      if declared == nil or Program.own?(program, module),
        do: Program.clauses(program, function)

    if clauses == nil do
      results = for shape <- declared || [@unknown], do: made(shape, :spec, 0)
      {%{results: made_in(results, {module, name, arity}), looks: [], waits: []}, seen}
    else
      context = %{
        program: program,
        side: side,
        module: module,
        seen: seen,
        env: %{},
        line: 0,
        aside?: false,
        looks: [],
        waits: []
      }

      {results, context} =
        Enum.flat_map_reduce(clauses, context, fn {meta, _, _, body}, context ->
          context |> at(meta) |> Map.put(:env, %{}) |> value(body)
        end)

      waits = List.delete(context.waits, function)
      results = for result <- results, result.by != :only_spec, do: result
      results = results |> made_in({module, name, arity}) |> few()
      promised = promised(declared || [], results, waits == [])

      found = %{
        results: results ++ made_in(promised, {module, name, arity}),
        looks: context.looks |> Enum.uniq() |> Enum.sort_by(& &1.line),
        waits: waits
      }

      {found, context.seen}
    end
  end

  defp made(shape, by, line), do: %{shape: shape, by: by, from: nil, line: line}

  defp made_in(results, function),
    do: for(result <- results, do: %{result | from: result.from || function})

  defp few(results) do
    results = Enum.uniq_by(results, &{&1.shape, &1.by, &1.from})
    if length(results) > @most, do: [hd(results) |> Map.put(:shape, @unknown)], else: results
  end

  # What the `@spec` lists, and nothing in the code looks like.
  defp promised(shapes, results, whole?) do
    known = Enum.reject(results, &unknown?(&1.shape))
    by = if whole? and length(known) == length(results), do: :only_spec, else: :spec

    for shape <- shapes,
        not unknown?(shape),
        Enum.all?(known, &(Shape.fits(shape, &1.shape) == :no)),
        do: made(shape, by, 0)
  end

  # `nil` when there is no `@spec`, and an empty list when it says that the function never returns.
  defp declared(program, {side, module, _, _} = function) do
    case Program.signatures(program, function) do
      [] ->
        nil

      signatures ->
        for {_, result, bounds} <- signatures,
            shape <- types(program, {result, Form.scope(side, module, bounds)}, 0),
            uniq: true,
            do: shape
    end
  end

  defp types(_, _, depth) when depth > @deepest_type, do: [@unknown]

  defp types(program, type, depth) do
    case Form.of(program, type) do
      :none ->
        []

      {:literal, literal} ->
        [literal]

      {:union, types} ->
        Enum.flat_map(types, &types(program, &1, depth))

      {:tuple, types} ->
        types |> Enum.map(&types(program, &1, depth + 1)) |> combined()

      {:map, named, _} ->
        [Shape.map(for {:__struct__, {:form, {:literal, name}}, _} <- named, do: name)]

      _ ->
        [@unknown]
    end
  end

  # All tuples with one of the shapes at each position. When there are too many, a position with several is left open.
  defp combined(positions) do
    count = positions |> Enum.map(&length/1) |> Enum.product()

    positions =
      if count > @most_combined,
        do: for(shapes <- positions, do: if(length(shapes) == 1, do: shapes, else: [@unknown])),
        else: positions

    for shapes <- product(positions), do: Shape.tuple(shapes)
  end

  defp product([]), do: [[]]

  defp product([shapes | rest]),
    do: for(shape <- shapes, more <- product(rest), do: [shape | more])

  # -- Expressions -------------------------------------------------------------------------------

  defp at(context, meta), do: %{context | line: meta[:line] || context.line}

  # After a part whose variables are gone.
  defp leave(inner, outer),
    do: %{inner | env: outer.env, line: outer.line, aside?: outer.aside?}

  defp one(context, shape), do: {[made(shape, :code, context.line)], context}

  # The results of an expression. An empty list says that it does not return.
  # A variable comes first, because it can have a name such as `for`.
  defp value(context, {name, _, scope} = variable) when is_atom(name) and is_atom(scope) do
    {Map.get(context.env, Reader.variable(variable), [made(@unknown, :code, 0)]), context}
  end

  defp value(context, {:__block__, _, []}), do: one(context, nil)

  defp value(context, {:__block__, _, codes}) do
    Enum.reduce(codes, {[], context}, fn code, {_, context} -> value(context, code) end)
  end

  defp value(context, {:=, _, [pattern, code]}) do
    {results, context} = value(context, code)
    taken = for r <- results, Shape.fits(pattern, r.shape) != :no, do: narrowed(r, pattern)
    {taken, bind(context, pattern, taken)}
  end

  defp value(context, {:case, meta, [subject, [do: clauses]]}) do
    context = at(context, meta)
    {results, inner} = value(context, subject)
    {results, inner} = look(inner, :case, untouched(results), clauses)
    {results, leave(inner, context)}
  end

  defp value(context, {:cond, _, [[do: clauses]]}) do
    Enum.flat_map_reduce(clauses, context, fn {:->, meta, [[test], body]}, context ->
      {_, inner} = context |> at(meta) |> value(test)
      {results, inner} = value(inner, body)
      {results, leave(inner, context)}
    end)
  end

  defp value(context, {:with, meta, [_ | _] = parts}) do
    {options, steps} = List.pop_at(parts, -1)
    {results, inner} = context |> at(meta) |> with_steps(steps, options, context)
    {results, leave(inner, context)}
  end

  defp value(context, {:try, _, [options]}) do
    {results, inner} = value(context, options[:do])
    inner = leave(inner, context)

    {results, inner} =
      if options[:else],
        do: look(inner, :else, untouched(results), options[:else]),
        else: {results, inner}

    {handled, inner} = bodies(inner, (options[:rescue] || []) ++ (options[:catch] || []))
    {_, inner} = value(inner, options[:after])
    {results ++ handled, leave(inner, context)}
  end

  defp value(context, {:receive, _, [options]}) do
    clauses = (options[:do] || []) ++ (options[:after] || [])
    {results, inner} = bodies(%{context | aside?: true}, clauses)
    {results, leave(inner, context)}
  end

  defp value(context, {:fn, _, clauses}) do
    {_, inner} = bodies(%{context | aside?: true}, clauses)
    one(leave(inner, context), @unknown)
  end

  defp value(context, {:for, _, parts}) do
    {_, inner} = all(%{context | aside?: true}, parts)
    one(leave(inner, context), @unknown)
  end

  defp value(context, {:->, _, _} = clause), do: bodies(context, [clause])
  defp value(context, {:<-, _, [_, code]}), do: value(context, code)
  defp value(context, {:&, _, _}), do: one(context, @unknown)
  defp value(context, {:{}, _, codes}), do: tuple(context, codes)
  defp value(context, {left, right}), do: tuple(context, [left, right])

  defp value(context, {:%{}, _, pairs}) do
    {_, inner} = all(context, pairs)
    one(leave(inner, context), Shape.map([]))
  end

  defp value(context, {:%, _, [struct, code]}) do
    {_, inner} = value(context, code)
    one(leave(inner, context), Shape.map(if is_atom(struct), do: [struct], else: []))
  end

  defp value(context, {:<<>>, _, segments}) do
    parts = for segment <- segments, do: with({:"::", _, [part, _]} <- segment, do: part)
    {_, inner} = all(context, parts)
    one(leave(inner, context), @unknown)
  end

  defp value(context, {{:., _, [module, name]}, meta, arguments})
       when is_atom(module) and is_atom(name) do
    {_, inner} = context |> at(meta) |> all(arguments)
    call(leave(inner, context), {module, name, length(arguments)})
  end

  # The function with all arguments, behind one with defaults, or the one that was overridden.
  defp value(context, {:super, [_ | _] = meta, arguments}) do
    {_, inner} = context |> at(meta) |> all(arguments)
    {_, name} = meta[:super]
    call(leave(inner, context), {context.module, name, length(arguments)})
  end

  defp value(context, {{:., _, parts}, _, arguments}) do
    {_, inner} = all(context, parts ++ arguments)
    one(leave(inner, context), @unknown)
  end

  defp value(context, {name, meta, arguments}) when is_atom(name) and is_list(arguments) do
    {_, inner} = context |> at(meta) |> all(arguments)
    context = leave(inner, context)
    arity = length(arguments)

    if Program.defined?(context.program, {context.side, context.module, name, arity}),
      do: call(context, {context.module, name, arity}),
      else: one(context, @unknown)
  end

  defp value(context, [_ | _] = codes) do
    {_, inner} = all(context, codes)
    one(leave(inner, context), Shape.list())
  end

  defp value(context, literal), do: one(context, literal)

  # Only for what is found inside.
  defp all(context, codes),
    do: Enum.map_reduce(codes, context, &value(&2, &1))

  defp tuple(context, codes) do
    {elements, inner} = all(context, codes)

    shapes =
      for results <- elements do
        shapes = results |> Enum.map(& &1.shape) |> Enum.uniq()
        if shapes == [] or Enum.any?(shapes, &unknown?/1), do: [@unknown], else: shapes
      end

    inner = leave(inner, context)
    {for(shape <- combined(shapes), do: made(shape, :code, context.line)), inner}
  end

  @never [error: 1, error: 2, error: 3, exit: 1, throw: 1, raise: 3, nif_error: 1, nif_error: 2]

  defp call(context, {:erlang, name, arity}) when {name, arity} in @never, do: {[], context}

  defp call(context, {module, name, arity}) do
    {found, seen} = function(context, {context.side, module, name, arity})
    {found.results, %{context | seen: seen, waits: Enum.uniq(found.waits ++ context.waits)}}
  end

  defp bodies(context, clauses) do
    Enum.flat_map_reduce(clauses, context, fn {:->, meta, [_, body]}, context ->
      {results, inner} = context |> at(meta) |> value(body)
      {results, leave(inner, context)}
    end)
  end

  # -- Decisions ---------------------------------------------------------------------------------

  # What is refused by a step goes to `else`, or is the result.
  defp with_steps(context, [], options, _), do: value(context, options[:do])

  defp with_steps(context, [{:<-, meta, [pattern, code]} | rest], options, outer) do
    context = at(context, meta)
    {results, context} = value(context, code)
    judged = for result <- results, do: {result, Shape.fits(pattern, result.shape)}
    refused = for {_, fit} = judged <- judged, fit != :yes, do: judged
    taken = for {result, fit} <- judged, fit != :no, do: narrowed(result, pattern)

    {refused, inner} =
      if options[:else],
        do: look(%{context | env: outer.env}, :with, refused, options[:else]),
        else: {Enum.map(refused, &elem(&1, 0)), context}

    {results, inner} =
      inner |> leave(context) |> bind(pattern, taken) |> with_steps(rest, options, outer)

    {refused ++ results, inner}
  end

  defp with_steps(context, [code | rest], options, outer) do
    {_, context} = value(context, code)
    with_steps(context, rest, options, outer)
  end

  defp untouched(results), do: Enum.map(results, &{&1, :no})

  # Goes through the clauses with everything that can come in, and notes what none of them takes. With each result comes how it
  # fitted so far. What no clause was certain to take is left for the next one.
  defp look(context, form, subject, clauses) do
    {results, {inner, left, lost}} =
      Enum.flat_map_reduce(clauses, {context, subject, []}, fn clause, {context, left, lost} ->
        {results, inner, here, left} = clause(context, clause, left)
        results = if here.taken == [] and subject != [], do: [], else: results
        {results, {leave(inner, context), left, here.lost ++ lost}}
      end)

    missing = for {result, :no} <- left, sure?(context.program, result), do: result
    {results, note(inner, form, called(missing), called(lost))}
  end

  defp clause(context, {:->, meta, [[pattern], body]}, left) do
    judged =
      for {result, before} <- left, do: {result, before, Shape.fits(pattern, result.shape)}

    taken = for {result, _, fit} <- judged, fit != :no, do: narrowed(result, pattern)
    {results, inner} = context |> at(meta) |> bind(pattern, taken) |> value(body)

    # An error that becomes another error, or is raised, is not lost.
    lost =
      if Shape.catches_all?(pattern, body) and not Enum.all?(results, &error?/1),
        do: for({%{shape: {:error, _}} = result, _, _} <- judged, do: result),
        else: []

    left = for {result, before, fit} <- judged, fit != :yes, do: {result, either(before, fit)}
    {results, inner, %{taken: taken, lost: lost}, left}
  end

  # The `@spec` of a library function often lists what only comes with certain options. A failure can always come.
  defp sure?(program, %{shape: shape, by: by, from: from} = result) do
    not unknown?(shape) and
      (by == :code or from == nil or Program.own?(program, elem(from, 0)) or shape == nil or
         error?(result))
  end

  defp either(:no, fit), do: fit
  defp either(before, _), do: before

  # What the function made by itself is no answer of another one.
  defp called(results), do: for(%{from: from} = result when from != nil <- results, do: result)

  defp note(context, form, missing, lost) do
    lost = Enum.reject(lost, &(&1.by == :only_spec))

    if (missing == [] and lost == []) or form == :else do
      context
    else
      look = %{
        form: form,
        line: context.line,
        aside?: context.aside?,
        missing: missing,
        lost: lost
      }

      %{context | looks: [look | context.looks]}
    end
  end

  defp error?(%{shape: shape}), do: shape == :error or match?([:error | _], Shape.elements(shape))
  defp unknown?(shape), do: Shape.unknown?(shape)
  defp narrowed(result, pattern), do: %{result | shape: Shape.meet(pattern, result.shape)}

  # -- Variables ---------------------------------------------------------------------------------

  defp bind(context, pattern, results),
    do: %{context | env: Map.merge(context.env, bound(pattern, results))}

  defp bound({:when, _, parts}, results), do: parts |> hd() |> bound(results)

  defp bound({:=, _, [left, right]}, results),
    do: Map.merge(bound(left, results), bound(right, results))

  defp bound({name, _, scope} = variable, results) when is_atom(name) and is_atom(scope),
    do: %{Reader.variable(variable) => results}

  defp bound(pattern, results) do
    case Shape.elements(pattern) do
      nil ->
        %{}

      patterns ->
        for {pattern, at} <- Enum.with_index(patterns), reduce: %{} do
          env -> Map.merge(env, bound(pattern, Enum.map(results, &element(&1, at))))
        end
    end
  end

  defp element(result, at) do
    case Shape.elements(result.shape) do
      nil -> %{result | shape: @unknown}
      shapes -> %{result | shape: Enum.at(shapes, at, @unknown)}
    end
  end
end
