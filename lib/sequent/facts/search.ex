defmodule Sequent.Facts.Search do
  @moduledoc """
  Finds equations between functions by running them.

  A proof about `rev(rev(xs))` needs to know how `rev` and `++` go together. Nobody wrote that down, but it can be observed:
  for all lists that one tries, `rev(xs ++ ys)` is `rev(ys) ++ rev(xs)`. This module builds small expressions from the
  functions that a claim is about, runs them with random arguments, and gives those pairs that always had the same result.

  Nothing that is found here is believed. Each equation is a claim like any other and has to be proved.

  ## How it goes

  Expressions are built by size, smallest first. One that has the same results as an earlier one gives an equation, and is
  not built upon: whatever holds for it follows from the equation and the earlier one. The random arguments come from a fixed
  seed, so the same functions give the same equations in every run.
  """

  alias Sequent.Calls
  alias Sequent.Generate
  alias Sequent.Peer
  alias Sequent.Program
  alias Sequent.Reads
  alias Sequent.Runner
  alias Sequent.Size
  alias Sequent.Types.Form

  @typedoc """
  An expression. A variable has the number of its sort and its own number. The operator `:cons` builds a list from an
  element and a list, `:tuple` a tuple, and `:+` adds two integers.
  """
  @type expression ::
          {:var, sort :: non_neg_integer(), non_neg_integer()}
          | {:literal, term()}
          | {operator(), [expression()]}
  @type operator :: Program.function_id() | :cons | :tuple | :+

  @typedoc "A function that is looked at: its types, and the name under which it can be run."
  @type subject :: %{
          function: Program.function_id(),
          run: {module(), atom()},
          types: [Form.typed()],
          result: Form.typed()
        }

  @typedoc "Two expressions that had the same results, and the types of the variables in them, in their order."
  @type equation :: {expression(), expression(), [Form.typed()]}

  # Expressions have at most this many parts, and at most this many of them are run.
  @largest 7
  @most_expressions 1_200
  # Each is run so many times. An equation is then tried with so many further arguments.
  @runs 40
  @further_runs 200
  @variables 3
  # Different types that are looked at, and equations that are given.
  @most_sorts 8
  @most_equations 60
  # In steps of the VM for each row, and in milliseconds, for all rows, for what does not count as steps. Each function has
  # already returned for most of what it is given.
  @steps 5_000
  @guard 500
  # A function that reached a limit so many times is not used any more. The search would mostly wait for it.
  @most_limits 3
  # Results of calls with the further arguments that are kept.
  @most_remembered 100
  # In words, for all rows together. A function that doubles its argument would soon fill the memory.
  @largest_results 40_000
  @largest_number 1_000
  # So many functions are followed from one of them to find those that it calls.
  @most_reached 60

  @doc """
  The equations that hold for all arguments that were tried, small ones first.

  An equation that speaks about none of the functions, such as `x + y = y + x`, is left out, and so is one that is a special
  case of another. What follows from an equation that comes before it is given apart, as `:later`. It should not be thrown
  away: nothing is proved yet, and it is often just what the proof of that equation needs.

  With a `Sequent.Peer` the functions run in that VM.
  """
  @spec equations(Program.t(), [subject()], Peer.t() | nil) ::
          %{first: [equation()], later: [equation()]}
  def equations(program, subjects, peer) do
    found =
      program
      |> groups(subjects)
      |> Enum.flat_map(&together(program, &1, peer))
      |> Enum.uniq_by(&without_sorts/1)
      |> Enum.reduce(%{first: [], later: []}, fn equation, found ->
        place = if follows?(equation, found.first), do: :later, else: :first
        Map.update!(found, place, &[equation | &1])
      end)

    Map.new(found, fn {place, equations} ->
      {place, equations |> Enum.reverse() |> Enum.take(@most_equations)}
    end)
  end

  # Groups number their types on their own.
  defp without_sorts({a, b, _}), do: {without_sort(a), without_sort(b)}

  defp without_sort({:var, _, number}), do: {:var, 0, number}
  defp without_sort({:literal, _} = literal), do: literal
  defp without_sort({operator, parts}), do: {operator, Enum.map(parts, &without_sort/1)}

  @doc """
  Does an equation follow from others by putting equals for equals?

  Each side is made as small as it gets. That does not find everything that follows, but most of it.
  """
  @spec follows?(equation(), [equation()]) :: boolean()
  def follows?({a, b, _}, equations), do: smallest(a, equations) == smallest(b, equations)

  # Each function is looked at with those that it calls, small groups first, and then all of them together. The number of
  # expressions grows quickly with the number of functions. What `rev` and `++` have to do with each other would not be found
  # in time among the expressions about trees, only because the claim is about a tree.
  defp groups(_, []), do: []

  defp groups(program, subjects) do
    groups =
      for %{function: function} <- subjects do
        reached = reached(program, [function], [])
        Enum.filter(subjects, &(&1.function in reached))
      end

    groups |> Enum.sort_by(&length/1) |> Enum.concat([subjects]) |> Enum.uniq()
  end

  defp reached(_, [], seen), do: seen
  defp reached(_, _, seen) when length(seen) > @most_reached, do: seen

  defp reached(program, [function | rest], seen) do
    if function in seen,
      do: reached(program, rest, seen),
      else: reached(program, called(program, function) ++ rest, [function | seen])
  end

  defp called(program, {side, module, _, _} = function) do
    calls = if Program.own?(program, module), do: Calls.of(program, function) || [], else: []
    for {module, name, arity} <- calls, do: {side, module, name, arity}
  end

  defp together(program, subjects, peer) do
    sorts = sorts(program, Enum.flat_map(subjects, &[&1.result | &1.types]))
    types = Enum.map(sorts, &elem(&1, 1))
    seed = {:facts, for(subject <- subjects, do: Tuple.delete_at(subject.function, 0))}
    wanted = types |> Enum.flat_map(&List.duplicate(&1, @variables))

    case Generate.values(program, wanted, seed: seed, count: 4 * (@runs + @further_runs)) do
      {:ok, rows} ->
        {rows, further} =
          rows
          |> Enum.filter(&small?/1)
          |> Enum.take(@runs + @further_runs)
          |> Enum.with_index(
            &if(rem(&2, 2) == 0, do: &1, else: Generate.close(program, &1, wanted))
          )
          |> Enum.split(@runs)

        work = %{
          operators: operators(program, sorts, subjects),
          fits: fits(program, types),
          rows: rows,
          further: further
        }

        work
        |> search_in(peer)
        |> Enum.map(fn {a, b} -> closed(a, b, types) end)

      _ ->
        []
    end
  end

  defp search_in(work, peer) do
    Reads.note(:ran)
    if peer, do: Peer.call(peer, {__MODULE__, :search, [work]}, []), else: search(work)
  end

  # Deep recursion over a large number takes too long to be of use here.
  defp small?(term) when is_integer(term), do: abs(term) <= @largest_number
  defp small?([head | tail]), do: small?(head) and small?(tail)
  defp small?(term) when is_tuple(term), do: term |> Tuple.to_list() |> small?()
  defp small?(term) when is_map(term), do: term |> Map.to_list() |> small?()
  defp small?(_), do: true

  # The variables of an equation get the numbers 0, 1, 2 in the order in which they appear.
  defp closed(a, b, types) do
    variables = Enum.uniq(variables(a) ++ variables(b))
    numbers = variables |> Enum.with_index() |> Map.new()
    number = &Map.fetch!(numbers, &1)

    {renamed(a, number), renamed(b, number),
     for({:var, sort, _} <- variables, do: Enum.at(types, sort))}
  end

  defp variables({:var, _, _} = variable), do: [variable]
  defp variables({:literal, _}), do: []
  defp variables({_, arguments}), do: Enum.flat_map(arguments, &variables/1)

  defp renamed({:var, sort, _} = variable, number), do: {:var, sort, number.(variable)}
  defp renamed({:literal, _} = literal, _), do: literal

  defp renamed({operator, arguments}, number),
    do: {operator, Enum.map(arguments, &renamed(&1, number))}

  # -- What expressions are made of --------------------------------------------------------------

  # The different types of all arguments and results, and of the parts from which values of these types are built.
  defp sorts(program, types), do: sorts(program, types, [])

  defp sorts(_, [], sorts), do: Enum.reverse(sorts)
  defp sorts(_, _, sorts) when length(sorts) == @most_sorts, do: Enum.reverse(sorts)

  defp sorts(program, [type | rest], sorts) do
    key = Form.key(program, type)

    if List.keymember?(sorts, key, 0) do
      sorts(program, rest, sorts)
    else
      parts = for {:build, _, parts} <- builders(program, type), part <- parts, do: part
      sorts(program, rest ++ for({:part, type} <- parts, do: type), [{key, type} | sorts])
    end
  end

  # The ways to build a value of a type: a literal, or an operator with parts. A part that can have only one value is fixed.
  defp builders(program, type) do
    case Form.of(program, type) do
      {:union, types} ->
        types |> Enum.flat_map(&builders(program, &1)) |> Enum.uniq()

      {:literal, literal} ->
        [{:literal, literal}]

      {:integer, low, _} when low in [nil, 0] ->
        [{:literal, 0}, {:literal, 1}]

      {:list, element, false} ->
        [{:literal, []}, {:build, :cons, [{:part, element}, {:part, type}]}]

      {:tuple, types} ->
        [{:build, :tuple, Enum.map(types, &part(program, &1))}]

      _ ->
        []
    end
  end

  defp part(program, type) do
    case Form.of(program, type) do
      {:literal, literal} -> {:fixed, {:literal, literal}}
      _ -> {:part, type}
    end
  end

  # Each operator with the sorts of its arguments, the sort of its result, and what it does.
  defp operators(program, sorts, subjects) do
    number = fn type ->
      key = Form.key(program, type)
      Enum.find_index(sorts, &(elem(&1, 0) == key))
    end

    built =
      for {{_, type}, sort} <- Enum.with_index(sorts), builder <- builders(program, type) do
        case builder do
          {:literal, _} = literal -> {literal, [], sort}
          {:build, operator, parts} -> {operator, Enum.map(parts, &numbered(&1, number)), sort}
        end
      end

    integers =
      for {{_, type}, sort} <- Enum.with_index(sorts),
          adds?(program, type),
          do: {:+, [sort, sort], sort}

    calls =
      for subject <- subjects,
          do:
            {{subject.function, subject.run}, Enum.map(subject.types, number),
             number.(subject.result)}

    # A type that was one too many has no number.
    for {_, arguments, result} = operator <- built ++ integers ++ calls,
        result != nil and nil not in arguments,
        do: operator
  end

  defp adds?(program, type),
    do: match?({:integer, low, nil} when low in [nil, 0], Form.of(program, type))

  defp numbered({:part, type}, number), do: number.(type)
  defp numbered(fixed, _), do: fixed

  # Which sorts can stand at the place of another one. Everything could stand for "any value", but then lists of lists of
  # lists would be built, and nobody has claims about those.
  defp fits(program, types) do
    numbered = Enum.with_index(types)

    for {wanted, at} <- numbered, into: %{} do
      others =
        for {type, other} <- numbered,
            other != at,
            Form.of(program, wanted) != :any,
            Form.within?(program, type, wanted),
            do: other

      {at, [at | others]}
    end
  end

  # -- Building and running ----------------------------------------------------------------------

  @doc false
  @spec search(map()) :: [{expression(), expression()}]
  def search(work) do
    column = &List.duplicate(&1, length(work.rows))
    literals = for {{:literal, literal}, [], sort} <- work.operators, do: {literal, sort}

    operators =
      for {operator, parts, sort} <- work.operators, not match?({:literal, _}, operator) do
        parts =
          Enum.map(parts, fn
            {:fixed, {:literal, literal}} -> {:fixed, {{:literal, literal}, column.(literal)}}
            sort -> sort
          end)

        {operator, parts, sort}
      end

    leaves =
      for({literal, sort} <- literals, do: {{:literal, literal}, sort, column.(literal)}) ++
        for sort <- 0..(map_size(work.fits) - 1), number <- 0..(@variables - 1) do
          at = sort * @variables + number
          {{:var, sort, number}, sort, Enum.map(work.rows, &Enum.at(&1, at))}
        end

    run =
      for {{function, run}, _, _} <- work.operators,
          is_tuple(function),
          into: %{},
          do: {function, run}

    start = %{
      seen: %{},
      built: %{},
      equations: [],
      left: @most_expressions,
      further: work.further,
      run: run,
      limits: %{},
      again: %{}
    }

    found = Enum.reduce(leaves, start, &add(&2, 1, &1))
    found = Enum.reduce(2..@largest, found, &level(&2, &1, operators, work.fits))

    # A special case is often found first, because it has fewer variables.
    found.equations
    |> Enum.reject(fn equation ->
      constant?(equation) or
        Enum.any?(found.equations, &(&1 != equation and special_case?(equation, &1)))
    end)
    |> Enum.reverse()
  end

  defp smallest({operator, arguments}, equations) when operator != :literal do
    expression = {operator, Enum.map(arguments, &smallest(&1, equations))}
    weight = weight(expression)

    smaller =
      Enum.find_value(equations, fn {a, b, _} ->
        Enum.find_value([{a, b}, {b, a}], fn {from, to} ->
          with {:ok, bound} <- matched([{from, expression}], %{}),
               true <- Enum.all?(variables(to), &is_map_key(bound, &1)),
               result = put(to, bound),
               true <- weight(result) < weight,
               do: result,
               else: (_ -> nil)
        end)
      end)

    if smaller, do: smallest(smaller, equations), else: expression
  end

  defp smallest(expression, _), do: expression

  # Any order will do in which there is no endless way down.
  defp weight(expression), do: {size(expression), expression}

  defp size({:var, _, _}), do: 1
  defp size({:literal, _}), do: 1
  defp size({_, arguments}), do: 1 + Enum.sum(Enum.map(arguments, &size/1))

  defp put({:var, _, _} = variable, bound), do: Map.fetch!(bound, variable)
  defp put({:literal, _} = literal, _), do: literal
  defp put({operator, arguments}, bound), do: {operator, Enum.map(arguments, &put(&1, bound))}

  defp constant?({a, b}), do: variables(a) == [] and variables(b) == []

  # All expressions of one size, from smaller ones. When there are too many, each operator gets the same share of them.
  defp level(found, size, operators, fits) do
    chosen =
      operators
      |> Enum.flat_map(fn {operator, parts, sort} ->
        Enum.with_index(
          for sizes <- splits(size - 1, Enum.count(parts, &is_integer/1)),
              arguments <- arguments(parts, sizes, found.built, fits),
              not needless?(operator, sort, arguments),
              do: {operator, sort, arguments}
        )
      end)
      |> Enum.sort_by(&elem(&1, 1))
      |> Enum.take(found.left)

    Enum.reduce(chosen, %{found | left: found.left - length(chosen)}, fn {{operator, sort,
                                                                           arguments}, _},
                                                                         found ->
      build(found, size, {operator, sort}, arguments)
    end)
  end

  # The engine knows how to add. So nothing is won by adding zero, by another order of the same numbers, by adding two natural
  # numbers once more as integers, or by a sum in a sum, unless there is a call in it.
  defp needless?(:+, sort, [{a, _, sort_a}, {b, _, sort_b}]) do
    {:literal, 0} in [a, b] or match?({:+, _}, a) or not in_order?(a, b) or
      (sort_a != sort and sort_b != sort)
  end

  defp needless?(_, _, _), do: false

  defp in_order?(a, {:+, [b, _]} = sum), do: a <= b and calls?(sum)
  defp in_order?(a, b), do: a <= b

  # All ways to share out a number of parts.
  defp splits(0, 0), do: [[]]
  defp splits(_, 0), do: []
  defp splits(total, 1), do: if(total > 0, do: [[total]], else: [])

  defp splits(total, count) do
    shares =
      for first <- 1..(total - count + 1)//1,
          rest <- splits(total - first, count - 1),
          do: [first | rest]

    # Parts of about the same size come first: `f(x) + f(y)` says more than `f(g(x)) + 1`.
    Enum.sort_by(shares, &(Enum.max(&1) - Enum.min(&1)))
  end

  defp arguments([], [], _, _), do: [[]]

  defp arguments([{:fixed, literal} | parts], sizes, built, fits),
    do:
      for(
        rest <- arguments(parts, sizes, built, fits),
        do: [Tuple.insert_at(literal, 2, nil) | rest]
      )

  defp arguments([sort | parts], [size | sizes], built, fits) do
    # The number 0 is there as an integer and as a natural number, for example.
    choices =
      for other <- fits[sort],
          {expression, results} <- built |> Map.get({size, other}, []) |> Enum.reverse(),
          do: {expression, results, other}

    choices = Enum.uniq_by(choices, &elem(&1, 0))

    for choice <- choices, rest <- arguments(parts, sizes, built, fits), do: [choice | rest]
  end

  defp build(found, size, {operator, sort}, arguments) do
    expressions = Enum.map(arguments, &elem(&1, 0))
    columns = Enum.map(arguments, &elem(&1, 1))

    tired? = Map.get(found.limits, name(operator), 0) == @most_limits

    case if(tired?, do: :error, else: results(operator, columns)) do
      {:ok, results} -> add(found, size, {{name(operator), expressions}, sort, results})
      :limit -> reached_limit(found, operator)
      :error -> found
    end
  end

  defp reached_limit(found, operator),
    do: %{found | limits: Map.update(found.limits, name(operator), 1, &(&1 + 1))}

  defp name({function, _}), do: function
  defp name(operator), do: operator

  # An expression with the same results as an earlier one gives an equation, if both also agree on the arguments that were kept
  # back. This is asked at once. A wrong equation would otherwise stand in the way of those that are special cases of it.
  defp add(found, size, {expression, sort, results}) do
    key = {sort, results}
    earlier = Map.get(found.seen, key, [])

    case equal(found, earlier, expression) do
      {:known, found} ->
        found

      {:limit, found} ->
        reached_limit(found, elem(expression, 0))

      {{:new, equation}, found} ->
        %{found | equations: [equation | found.equations]}

      {:no, found} ->
        choice = {expression, results}
        built = Map.update(found.built, {size, sort}, [choice], &[choice | &1])
        %{found | seen: Map.put(found.seen, key, [expression | earlier]), built: built}
    end
  end

  defp equal(found, [], _), do: {:no, found}

  defp equal(found, earlier, expression) do
    if Enum.any?(earlier, &known?(found, {&1, expression})) do
      {:known, found}
    else
      case evaluate(expression, found) do
        {{:ok, _} = results, found} -> equal_to(results, found, earlier, expression)
        {:limit, found} -> {:limit, found}
        {:error, found} -> {:no, found}
      end
    end
  end

  defp equal_to(results, found, earlier, expression) do
    Enum.reduce_while(earlier, {:no, found}, fn other, {_, found} ->
      case evaluate(other, found) do
        {^results, found} -> {:halt, {{:new, {other, expression}}, found}}
        {_, found} -> {:cont, {:no, found}}
      end
    end)
  end

  # Without a call it is about numbers and lists only, and the engine knows those.
  defp known?(found, {a, b} = equation) do
    not (calls?(a) or calls?(b)) or Enum.sort(added(a)) == Enum.sort(added(b)) or
      Enum.any?(found.equations, &special_case?(equation, &1))
  end

  # What is added up in a sum.
  defp added({:+, arguments}), do: Enum.flat_map(arguments, &added/1)
  defp added(expression), do: [expression]

  defp calls?({kind, _}) when kind == :literal, do: false
  defp calls?({:var, _, _}), do: false
  defp calls?({operator, _}) when is_tuple(operator), do: true
  defp calls?({_, arguments}), do: Enum.any?(arguments, &calls?/1)

  # What an operator gives for each row of arguments. An expression that raises or takes long for one row is not looked at.
  defp results(:cons, [heads, tails]), do: {:ok, Enum.zip_with(heads, tails, &[&1 | &2])}
  defp results(:tuple, columns), do: {:ok, Enum.zip(columns)}

  # A function can give something else than its `@spec` says, and the sum of two floats can be too large.
  defp results(:+, [a, b]) do
    {:ok, Enum.zip_with(a, b, &(&1 + &2))}
  rescue
    ArithmeticError -> :error
  end

  defp results({_, {module, name}}, columns) do
    rows = Enum.zip_with(columns, & &1)

    outcome =
      Runner.run(
        fn ->
          results = Enum.map(rows, &apply(module, name, &1))
          if Size.within?(results, @largest_results), do: {:ok, results}, else: :error
        end,
        reductions: @steps * length(rows),
        guard: @guard
      )

    case outcome do
      {:returned, results} -> results
      :limit -> :limit
      _ -> :error
    end
  end

  # Is one equation the other one, with something in place of its variables?
  defp special_case?({a, b}, {general_a, general_b}) do
    matched([{general_a, a}, {general_b, b}], %{}) != :error or
      matched([{general_b, a}, {general_a, b}], %{}) != :error
  end

  # What stands for each variable, when every first expression is to become the second one.
  defp matched([], bound), do: {:ok, bound}

  defp matched([{{:var, _, _} = variable, expression} | rest], bound) do
    case bound do
      %{^variable => ^expression} -> matched(rest, bound)
      %{^variable => _} -> :error
      _ -> matched(rest, Map.put(bound, variable, expression))
    end
  end

  defp matched([{{:literal, literal}, {:literal, literal}} | rest], bound),
    do: matched(rest, bound)

  defp matched([{{operator, general}, {operator, special}} | rest], bound)
       when operator != :literal,
       do: matched(Enum.zip(general, special) ++ rest, bound)

  defp matched(_, _), do: :error

  # What an expression gives for each row of the further arguments. Calls are remembered, because they come back often.
  defp evaluate({:literal, literal}, found),
    do: {{:ok, Enum.map(found.further, fn _ -> literal end)}, found}

  defp evaluate({:var, sort, number}, found),
    do: {{:ok, Enum.map(found.further, &Enum.at(&1, sort * @variables + number))}, found}

  defp evaluate(expression, %{again: again} = found) when is_map_key(again, expression),
    do: {again[expression], found}

  defp evaluate({operator, arguments} = expression, found) do
    {columns, found} = Enum.map_reduce(arguments, found, &evaluate/2)

    results =
      cond do
        :limit in columns -> :limit
        :error in columns -> :error
        true -> results(with_run(operator, found), for({:ok, column} <- columns, do: column))
      end

    {results, remember(found, expression, results)}
  end

  defp with_run(operator, found) when is_tuple(operator), do: {operator, found.run[operator]}
  defp with_run(operator, _), do: operator

  defp remember(found, {operator, _} = expression, results)
       when is_tuple(operator) and map_size(found.again) < @most_remembered,
       do: put_in(found.again[expression], results)

  defp remember(found, _, _), do: found
end
