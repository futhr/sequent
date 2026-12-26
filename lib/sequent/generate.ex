defmodule Sequent.Generate do
  @moduledoc """
  Makes random arguments that fit a `@spec`, and makes a failing one smaller.

  The same function and seed give the same arguments in every run and on every machine. The first ones are small and
  awkward: zero, empty, `nil`, limits. Literals that stand in the code are used too, with their neighbours, because
  a number in a guard is where behaviour changes.

  A type with a part that is not understood has no generator. An argument that might not fit the `@spec`
  proves nothing about a function.
  """

  alias Sequent.Program
  alias Sequent.Types.Form
  alias Sequent.Types.Member

  @typedoc "Numbers, atoms and texts that stand in the code of a function."
  @type literals :: %{
          integers: [integer()],
          atoms: [atom()],
          binaries: [binary()],
          others: [term()]
        }

  @no_literals %{integers: [], atoms: [], binaries: [], others: []}
  @atoms [nil, true, false, :ok, :error, :a, :b]
  @integers [
    0,
    1,
    -1,
    2,
    3,
    7,
    10,
    -10,
    100,
    255,
    256,
    65_536,
    -4_294_967_296,
    18_446_744_073_709_551_616
  ]
  @floats [0.0, -0.0, 1.0, -1.5, 0.1, 1.0e300, 1.0e-300]
  @binaries [
    "",
    "a",
    "ab",
    " ",
    "0",
    "12",
    "-1",
    "a b",
    "é",
    "日本",
    "A,b",
    "\n",
    <<255>>,
    <<0, 1>>
  ]
  # Values nest at most this deep. Below that, only the simplest alternative of a type is taken.
  # These have a generator of their own, see `known/3`.
  @known [Date, DateTime, MapSet, NaiveDateTime, Range, Regex, Time]

  @deepest 5
  # When an input is made smaller, so many different numbers are looked at.
  @most_numbers 8

  @doc """
  A list of argument lists for a signature.

  Options: `:seed`, any term; `:count`, 400 when left out; and `:literals`, see `literals/2`.

      iex> program = Sequent.Program.new()
      iex> signature = hd(Sequent.Program.signatures(program, {:new, Integer, :pow, 2}))
      iex> {:ok, arguments} = Sequent.Generate.arguments(program, {:new, Integer}, signature, count: 50)
      iex> Enum.all?(arguments, fn [base, exponent] -> is_integer(base) and exponent >= 0 end)
      true
  """
  @spec arguments(Program.t(), {Program.side(), module()}, Sequent.Reader.signature(), keyword()) ::
          {:ok, [[term()]]} | {:error, :no_generator}
  def arguments(program, {side, module}, {types, _, bounds}, opts \\ []) do
    scope = Form.scope(side, module, bounds)
    values(program, Enum.map(types, &{&1, scope}), opts)
  end

  @doc "Like `arguments/4`, for types with their scope."
  @spec values(Program.t(), [Form.typed()], keyword()) ::
          {:ok, [[term()]]} | {:error, :no_generator}
  def values(program, types, opts \\ []) do
    count = Keyword.get(opts, :count, 400)
    context = %{program: program, literals: Keyword.get(opts, :literals, @no_literals)}

    seeded(Keyword.get(opts, :seed, 0), fn ->
      {:ok,
       for n <- 1..count//1 do
         row = together(types, context, size(n))
         if rem(n, 4) == 0, do: close(program, row, types), else: row
       end}
    end)
  catch
    {:sequent, :no_generator} -> {:error, :no_generator}
  end

  @doc """
  The same values with small numbers in place of the others, where the types allow it.

  Two random numbers are hardly ever the same, or next to each other. Much code decides just that: is this the author, does
  one range begin where the other one ends? With numbers from 0 to 3 it happens all the time.

      iex> program = Sequent.Program.new()
      iex> types = [{:form, {:integer, nil, nil}}, {:form, {:integer, 1, nil}}, {:form, {:integer, 50, 60}}]
      iex> Sequent.Generate.close(program, [-1_024, 4_096, 55], types)
      [0, 2, 55]
  """
  @spec close(Program.t(), [term()], [Form.typed()]) :: [term()]
  def close(program, values, types) do
    for {value, type} <- Enum.zip(values, types) do
      Enum.find(
        [smaller(value, 4, 0), smaller(value, 3, 1)],
        value,
        &(Member.of?(program, &1, type) == true)
      )
    end
  end

  defp smaller(term, many, first) when is_integer(term), do: rem(abs(term), many) + first

  defp smaller([head | tail], many, first),
    do: [smaller(head, many, first) | smaller(tail, many, first)]

  defp smaller(term, many, first) when is_tuple(term),
    do: term |> Tuple.to_list() |> smaller(many, first) |> List.to_tuple()

  defp smaller(%_{} = struct, _, _), do: struct

  defp smaller(term, many, first) when is_map(term),
    do: Map.new(term, fn {key, value} -> {key, smaller(value, many, first)} end)

  defp smaller(term, _, _), do: term

  # The arguments of a call, or the elements of a tuple. Two equal ones are rare among random values, and code often has a
  # case for them. So now and then one is taken over from another. An integer is sometimes taken over as a float: the two are
  # equal, but not the same.
  defp together(types, context, size) do
    values = Enum.map(types, &value(&1, context, size))

    if match?([_, _ | _], values) and uniform(6) == 1 do
      from = Enum.at(values, uniform(length(values)) - 1)
      to = uniform(length(values)) - 1
      as_float? = is_integer(from) and abs(from) < 1_000_000 and uniform(2) == 1
      taken = if as_float?, do: from / 1, else: from

      if Member.of?(context.program, taken, Enum.at(types, to)) == true,
        do: List.replace_at(values, to, taken),
        else: values
    else
      values
    end
  end

  # The first inputs are small. Later ones grow, and start again.
  defp size(n), do: {0, rem(div(n, 4), 7) + 1}

  # The generator of random numbers belongs to the process, so it is put back.
  defp seeded(seed, fun) do
    before = :rand.export_seed()

    <<a::64, b::64, c::64, _::binary>> =
      :crypto.hash(:sha256, :erlang.term_to_binary(seed, [:deterministic]))

    :rand.seed(:exsss, {a, b, c})

    try do
      fun.()
    after
      if before == :undefined, do: Process.delete(:rand_seed), else: :rand.seed(before)
    end
  end

  # -- One value ---------------------------------------------------------------------------------

  @doc "Is this a type of the standard library for which there is a generator of its own?"
  @spec known?(Form.typed()) :: boolean()
  def known?({{:remote_type, _, [{:atom, _, module}, {:atom, _, :t}, _]}, _}),
    do: module in @known

  def known?(_), do: false

  defp value(type, context, size) do
    case known(type, context) do
      {:ok, known} ->
        known

      :error ->
        context.program
        |> Form.of(type)
        |> form(context, size)
    end
  end

  @doc """
  Could a program have made this value? Some structs of the standard library obey rules that their type does not state.

      iex> Enum.map([%{~D[2024-02-29] | year: 2023}, [~D[2024-02-29]], MapSet.new([1])], &Sequent.Generate.possible?/1)
      [false, true, true]
  """
  @spec possible?(term()) :: boolean()
  def possible?([head | tail]), do: possible?(head) and possible?(tail)
  def possible?(value) when is_tuple(value), do: value |> Tuple.to_list() |> possible?()

  def possible?(value) when is_map(value),
    do: obeys?(value) and value |> :maps.to_list() |> possible?()

  def possible?(_), do: true

  defp obeys?(%Date{} = date), do: date?(date)
  defp obeys?(%Time{} = time), do: time?(time)
  defp obeys?(%NaiveDateTime{} = moment), do: date?(moment) and time?(moment)

  defp obeys?(%DateTime{} = moment) do
    zone = Map.take(moment, [:time_zone, :zone_abbr, :utc_offset, :std_offset])
    utc = %{time_zone: "Etc/UTC", zone_abbr: "UTC", utc_offset: 0, std_offset: 0}
    zone == utc and date?(moment) and time?(moment)
  end

  defp obeys?(%MapSet{map: map}), do: is_map(map) and Enum.all?(:maps.values(map), &(&1 == []))
  defp obeys?(%Range{step: step}), do: step != 0
  defp obeys?(%Regex{re_pattern: pattern}), do: is_tuple(pattern)
  defp obeys?(_), do: true

  defp date?(%{calendar: calendar, year: year, month: month, day: day}) do
    calendar == Calendar.ISO and Enum.all?([year, month, day], &is_integer/1) and
      Calendar.ISO.valid_date?(year, month, day)
  end

  defp time?(%{hour: hour, minute: minute, second: second, microsecond: {_, _} = microsecond}) do
    Enum.all?([hour, minute, second | Tuple.to_list(microsecond)], &is_integer/1) and
      Calendar.ISO.valid_time?(hour, minute, second, microsecond)
  end

  defp time?(_), do: false

  # Types of the standard library whose values obey rules that the type does not state. See `possible?/1`.
  defp known(
         {{:remote_type, _, [{:atom, _, module}, {:atom, _, :t}, arguments]}, scope},
         context
       ),
       do: known(module, Enum.map(arguments, &{&1, scope}), context)

  defp known(_, _), do: :error

  defp known(Date, [], _), do: {:ok, Date.from_gregorian_days(day())}

  defp known(Time, [], _),
    do: {:ok, Time.from_seconds_after_midnight(uniform(86_400) - 1, microsecond())}

  defp known(NaiveDateTime, [], _),
    do: {:ok, NaiveDateTime.from_gregorian_seconds(second(), microsecond())}

  defp known(DateTime, [], _), do: {:ok, DateTime.from_gregorian_seconds(second(), microsecond())}
  defp known(MapSet, [], context), do: known(MapSet, [{:form, :any}], context)
  defp known(MapSet, [type], context), do: {:ok, MapSet.new(some(type, context, {2, 3}))}

  defp known(Range, [], _),
    do: {:ok, Range.new(uniform(12) - 4, uniform(12) - 4, pick([1, 1, 2, -1]))}

  defp known(Regex, [], _), do: {:ok, pick([~r/a/, ~r/^\d+$/, ~r/(b)(c)?/u])}
  defp known(_, _, _), do: :error

  defp second, do: day() * 86_400 + uniform(86_399)

  defp day,
    do: pick([738_000 + uniform(3_000), 730_000 + uniform(20_000), 1 + uniform(1_000_000)])

  defp microsecond, do: pick([{0, 0}, {0, 6}, {uniform(999) * 1_000, 3}, {uniform(999_999), 6}])

  defp form(:any, context, {depth, width}), do: anything(context, depth, width)
  defp form({:literal, literal}, _, _), do: literal
  defp form({:integer, low, high}, context, _), do: integer(low, high, context)
  defp form(:atom, context, _), do: pick(@atoms ++ context.literals.atoms)
  defp form(:float, _, _), do: pick(@floats ++ [:rand.uniform() * 100, -:rand.uniform()])
  defp form(:pid, _, _), do: self()
  defp form(:reference, _, _), do: make_ref()
  defp form({:bits, base, unit}, context, _), do: bits(base, unit, context)

  defp form({:list, element, nonempty?}, context, {depth, width}),
    do: list(element, nonempty?, context, {min(depth, @deepest), width})

  defp form({:cell, head, tail}, context, size) do
    [first, rest] = together([head, tail], context, deeper(size))
    [first | rest]
  end

  defp form(:tuple, context, {depth, _}),
    do: List.to_tuple(some({:form, :any}, context, {depth + 1, 3}))

  defp form({:tuple, types}, context, size),
    do: types |> together(context, deeper(size)) |> List.to_tuple()

  defp form(:map, context, {depth, _}) do
    pair = {:form, {:tuple, [{:form, :any}, {:form, :any}]}}
    Map.new(some(pair, context, {depth + 1, 3}))
  end

  defp form({:map, named, others}, context, size), do: map(named, others, context, size)
  defp form(:struct, _, _), do: pick([1..3, MapSet.new([1]), %URI{path: "a"}])

  defp form({:function, types, result}, context, size) do
    arity = types && length(types)
    made(arity || uniform(3) - 1, plan(result || {:form, :any}, arity, context, deeper(size)))
  end

  defp form({:union, types}, context, size), do: union(types, context, size)
  defp form({:partly, _, _, narrower}, context, size), do: value(narrower, context, size)
  defp form(_, _, _), do: throw({:sequent, :no_generator})

  defp deeper({depth, width}), do: {depth + 1, max(width - 1, 1)}

  # A type can refer to itself. Deep inside, an alternative that ends is taken, if there is one.
  defp union(types, context, {depth, _} = size) do
    usable = Enum.filter(types, &generator?(&1, context))
    if usable == [], do: throw({:sequent, :no_generator})

    value(
      pick(if(depth >= @deepest, do: ending(usable, context), else: usable)),
      context,
      deeper_only(size)
    )
  end

  # The alternatives that come to an end soonest: those without parts, or else those that do not contain themselves. In
  # `expression :: {:number, integer()} | {:sum, expression(), expression()}` that is the first one.
  defp ending(types, context) do
    choices = [
      &simple?(&1, context),
      &(not Form.recursive?(context.program, &1)),
      fn _ -> true end
    ]

    Enum.find_value(choices, fn choice -> with [] <- Enum.filter(types, choice), do: nil end)
  end

  defp deeper_only({depth, width}), do: {depth + 1, width}

  defp simple?(type, context) do
    case Form.of(context.program, type) do
      {kind, _} when kind in [:tuple, :union] -> false
      {kind, _, _} when kind in [:list, :cell, :map, :function] -> false
      _ -> true
    end
  end

  # An alternative without a generator can be left out: what the others give still has the type.
  defp generator?(type, context) do
    case Form.of(context.program, type) do
      form when form in [:none, :port] -> false
      {:partly, _, _, narrower} -> narrower != {:form, :none}
      _ -> true
    end
  end

  defp anything(context, depth, width) do
    simple = [:atom, {:integer, nil, nil}, {:bits, 0, 8}, {:literal, []}, :float]

    nested = [
      {:list, {:form, :any}, false},
      :tuple,
      :map,
      {:bits, 0, 1},
      {:function, [{:form, :any}], nil}
    ]

    choice = pick([:other, :simple, :simple, :nested])

    cond do
      choice == :other and context.literals.others != [] ->
        pick(context.literals.others)

      choice == :nested and depth < @deepest ->
        value({:form, pick(nested)}, context, {depth + 1, min(width, 3)})

      true ->
        value({:form, pick(simple)}, context, {depth, width})
    end
  end

  # Half of the numbers are ordinary ones. The others are near a limit or a literal, or are awkward in general.
  defp integer(low, high, context) do
    fits? = &((low == nil or &1 >= low) and (high == nil or &1 <= high))

    limits =
      for limit <- [low, high | context.literals.integers],
          limit != nil,
          distance <- [-1, 0, 1],
          do: limit + distance

    from = low || min(-20, (high || 0) - 40)
    to = high || max(20, from + 40)
    random = from + uniform(to - from + 1) - 1
    near = pick([random | Enum.filter(limits, fits?)])
    awkward = pick([random | Enum.filter(@integers, fits?)])
    pick([random, random, near, awkward])
  end

  defp bits(0, 8, context),
    do: pick([text(), text(), pick(@binaries ++ context.literals.binaries)])

  defp bits(0, 1, context),
    do: pick([bits(0, 8, context), bits(0, 8, context), <<5::3>>, <<1, 2::7>>])

  defp bits(base, unit, _) do
    size = base + unit * (uniform(4) - 1)
    <<random::bitstring-size(^size), _::bitstring>> = <<:rand.bytes(div(size, 8) + 1)::binary>>
    random
  end

  defp text do
    letters = ~c"abcxyz019 _-.,AZé"
    1..uniform(6) |> Enum.map(fn _ -> pick(letters) end) |> List.to_string()
  end

  defp list(element, nonempty?, context, {depth, width}) do
    elements = if depth >= @deepest, do: [], else: some(element, context, {depth + 1, width})
    if elements == [] and nonempty?, do: [value(element, context, {depth + 1, 1})], else: elements
  end

  # Up to `width` values. Now and then one of them occurs twice.
  defp some(type, context, {depth, width}) do
    values =
      for _ <- 1..(uniform(width + 1) - 1)//1,
          do: value(type, context, {depth, max(width - 1, 1)})

    if values != [] and uniform(5) == 1, do: [hd(values) | values], else: values
  end

  defp map(named, others, context, size) do
    fields =
      for {key, type, need} <- named,
          need == :required or (uniform(2) == 1 and Form.of(context.program, type) != :none),
          into: %{} do
        {key, value(type, context, deeper(size))}
      end

    if others == [] do
      fields
    else
      {depth, width} = size
      pairs = for {key, type} <- others, do: {:form, {:tuple, [key, type]}}
      more = some({:form, {:union, pairs}}, context, {depth + 1, min(width, 3)})
      Map.merge(Map.new(more), fields)
    end
  end

  # -- Functions ---------------------------------------------------------------------------------

  @doc "A function that ignores its arguments. `source/1` can write it down."
  @spec constant(arity(), term()) :: (... -> term())
  def constant(arity, value), do: made(arity, {[], {:value, value}})

  # What a made function does: answers for some arguments, and one for all others. That is either a value, or a tuple with
  # the arguments in it. All of it is in one variable, so that it can be read from the function again.
  defp made(0, plan), do: fn -> answer(plan, []) end
  defp made(1, plan), do: fn a -> answer(plan, [a]) end
  defp made(2, plan), do: fn a, b -> answer(plan, [a, b]) end
  defp made(3, plan), do: fn a, b, c -> answer(plan, [a, b, c]) end
  defp made(4, plan), do: fn a, b, c, d -> answer(plan, [a, b, c, d]) end
  defp made(_, _), do: throw({:sequent, :no_generator})

  defp answer({answers, otherwise}, arguments) do
    case {Enum.find(answers, &(elem(&1, 0) === arguments)), otherwise} do
      {{_, value}, _} -> value
      {nil, {:value, value}} -> value
      {nil, :arguments} -> List.to_tuple(arguments)
    end
  end

  defp plan(result, arity, context, size) do
    otherwise =
      if arity != 0 and result == {:form, :any} and uniform(3) == 1,
        do: :arguments,
        else: {:value, value(result, context, size)}

    answers =
      for _ <- 1..(uniform(3) - 1)//1, arity not in [0, nil] do
        {for(_ <- 1..arity, do: anything(context, @deepest, 1)), value(result, context, size)}
      end

    {Enum.uniq_by(answers, &elem(&1, 0)), otherwise}
  end

  defp plan_of(function) do
    with true <- is_function(function),
         {:module, __MODULE__} <- :erlang.fun_info(function, :module),
         {:env, [{answers, otherwise}]} <- :erlang.fun_info(function, :env) do
      {:arity, arity} = :erlang.fun_info(function, :arity)
      {arity, {answers, otherwise}}
    else
      _ -> nil
    end
  end

  @doc """
  Writes a value as Elixir source, or says that it cannot be written.

      iex> Sequent.Generate.source([1, Sequent.Generate.constant(1, :a)])
      {:ok, "[1, fn _ -> :a end]"}
      iex> Sequent.Generate.source({self(), make_ref()})
      {:ok, "{self(), make_ref()}"}
      iex> Sequent.Generate.source(&String.trim(&1, "x"))
      :error

  The functions that this module makes are written as they behave:

      fn
        0 -> :a
        a -> {a}
      end
  """
  @spec source(term()) :: {:ok, String.t()} | :error
  def source(value) do
    {:ok, value |> quoted() |> Macro.to_string()}
  catch
    {:sequent, :no_source} -> :error
  end

  defp quoted(value) when is_function(value) do
    case plan_of(value) do
      {arity, {answers, otherwise}} ->
        clauses =
          for {arguments, value} <- answers,
              do: {:->, [], [Enum.map(arguments, &quoted/1), quoted(value)]}

        {:fn, [], Enum.concat(clauses, [last_clause(arity, otherwise)])}

      nil ->
        named_function(value)
    end
  end

  defp quoted([]), do: []

  defp quoted(value) when is_list(value) do
    case List.improper?(value) do
      true -> improper(value)
      false -> Enum.map(value, &quoted/1)
    end
  end

  defp quoted(value) when is_tuple(value),
    do: {:{}, [], value |> Tuple.to_list() |> Enum.map(&quoted/1)}

  defp quoted(first..last//step), do: quote(do: unquote(first)..unquote(last)//unquote(step))

  defp quoted(%module{} = value) do
    text = inspect(value, limit: :infinity, printable_limit: :infinity)

    # Dates, sets and the like print themselves as code. Other structs are written field by field.
    case not String.starts_with?(text, "#") and Code.string_to_quoted(text) do
      {:ok, code} ->
        code

      _ ->
        {:%, [],
         [
           module,
           {:%{}, [],
            value |> Map.from_struct() |> Enum.sort() |> Enum.map(fn {k, v} -> {k, quoted(v)} end)}
         ]}
    end
  end

  defp quoted(value) when is_map(value) do
    {:%{}, [],
     value |> Enum.sort() |> Enum.map(fn {key, value} -> {quoted(key), quoted(value)} end)}
  end

  # The process that made the value may be in another VM. Any other one is as good.
  defp quoted(value) when is_pid(value), do: quote(do: self())
  defp quoted(value) when is_reference(value), do: quote(do: make_ref())
  defp quoted(value) when is_port(value), do: throw({:sequent, :no_source})

  defp quoted(value) when is_bitstring(value) and not is_binary(value),
    do: value |> inspect(limit: :infinity) |> Code.string_to_quoted!()

  defp quoted(value), do: value

  defp last_clause(arity, {:value, value}),
    do: {:->, [], [List.duplicate({:_, [], nil}, arity), quoted(value)]}

  defp last_clause(arity, :arguments) do
    names = for name <- Enum.take([:a, :b, :c, :d], arity), do: {name, [], nil}
    {:->, [], [names, {:{}, [], names}]}
  end

  defp improper([head | tail]) when is_list(tail), do: [quoted(head) | improper(tail)]
  defp improper([head | tail]), do: [{:|, [], [quoted(head), quoted(tail)]}]

  defp named_function(value) do
    {:module, module} = :erlang.fun_info(value, :module)
    {:name, name} = :erlang.fun_info(value, :name)
    {:arity, arity} = :erlang.fun_info(value, :arity)

    if :erlang.fun_info(value, :type) == {:type, :external},
      do: Code.string_to_quoted!("&#{inspect(module)}.#{name}/#{arity}"),
      else: throw({:sequent, :no_source})
  end

  # -- Making a failing input smaller ------------------------------------------------------------

  @doc """
  Looks for smaller arguments that still fail.

  Tries one change at a time and keeps the first that `fails?` accepts. Arguments that would not fit their types are not
  tried. Stops after 500 attempts.

      iex> program = Sequent.Program.new()
      iex> types = [{:form, {:list, {:form, {:integer, nil, nil}}, false}}]
      iex> Sequent.Generate.shrink(program, types, [[4, 90, 3, -2]], fn [list] -> Enum.any?(list, & &1 > 10) end)
      [[11]]
  """
  @spec shrink(Program.t(), [Form.typed()], [term()], ([term()] -> boolean())) :: [term()]
  def shrink(program, types, arguments, fails?),
    do: shrink_with(program, types, arguments, &Enum.find_index(&1, fails?))

  @doc """
  Like `shrink/4`, for when it is cheaper to try many at once.

  `first_failing` gets a list of candidates and gives the position of the first that fails, or `nil`.
  """
  @spec shrink_with(Program.t(), [Form.typed()], [term()], ([[term()]] -> non_neg_integer() | nil)) ::
          [term()]
  def shrink_with(program, types, arguments, first_failing),
    do: shrink_with(program, types, arguments, first_failing, 500)

  defp shrink_with(program, types, arguments, first_failing, attempts) do
    one_changed =
      for {argument, position} <- Enum.with_index(arguments),
          smaller <- smaller(argument),
          fits?(program, {smaller, Enum.at(types, position)}),
          do: List.replace_at(arguments, position, smaller)

    candidates = Enum.take(one_changed ++ numbers_changed(program, types, arguments), attempts)

    case first_failing.(candidates) do
      nil ->
        arguments

      index ->
        shrink_with(
          program,
          types,
          Enum.at(candidates, index),
          first_failing,
          attempts - index - 1
        )
    end
  end

  # The same number in several places is made smaller in all of them. Alone, none of them could change.
  defp numbers_changed(program, types, arguments) do
    for number <- arguments |> numbers([]) |> Enum.uniq() |> Enum.take(@most_numbers),
        smaller <- smaller(number),
        changed = replace(arguments, number, smaller),
        changed |> Enum.zip(types) |> Enum.all?(&fits?(program, &1)),
        do: changed
  end

  defp fits?(program, {value, type}),
    do: is_function(value) or Member.of?(program, value, type) == true

  defp numbers(value, found) when is_integer(value), do: [value | found]
  defp numbers([head | tail], found), do: numbers(tail, numbers(head, found))
  defp numbers(value, found) when is_tuple(value), do: value |> Tuple.to_list() |> numbers(found)
  defp numbers(_, found), do: found

  defp replace(number, number, new), do: new
  defp replace(value, number, new) when is_float(value) and value == number, do: new / 1
  defp replace([head | tail], old, new), do: [replace(head, old, new) | replace(tail, old, new)]

  defp replace(value, old, new) when is_tuple(value),
    do: value |> Tuple.to_list() |> replace(old, new) |> List.to_tuple()

  defp replace(value, _, _), do: value

  @doc """
  The position of the first failing candidate, when `first_failing` is asked about at most `size` of them at a time.

      iex> Sequent.Generate.first_of([1, 2, 3, 4, 5], 2, fn some -> Enum.find_index(some, & &1 > 3) end)
      3
  """
  @spec first_of([item], pos_integer(), ([item] -> non_neg_integer() | nil)) ::
          non_neg_integer() | nil
        when item: term()
  def first_of(candidates, size, first_failing) do
    candidates
    |> Enum.chunk_every(size)
    |> Enum.with_index()
    |> Enum.find_value(fn {some, index} ->
      position = first_failing.(some)
      position && index * size + position
    end)
  end

  # Simpler values, the simplest first. Where anything is allowed, a number is simpler than an atom or a text.
  defp smaller(value) when is_atom(value) or (is_bitstring(value) and not is_binary(value)),
    do: [0, 1]

  defp smaller(0), do: []

  defp smaller(value) when is_integer(value) do
    toward_zero = if value > 0, do: value - 1, else: value + 1
    Enum.uniq([0, div(value, 2), div(value * 9, 10), toward_zero, abs(value)]) -- [value]
  end

  defp smaller(value) when is_float(value),
    do: Enum.reject([0.0, 1.0, Float.round(value)], &(abs(&1) >= abs(value)))

  defp smaller(""), do: [0, 1]

  defp smaller(value) when is_binary(value) do
    half = div(byte_size(value), 2)
    <<_, rest::binary>> = value
    size = byte_size(value) - 1

    Enum.uniq([
      0,
      "",
      binary_part(value, 0, half),
      rest,
      binary_part(value, 0, size),
      String.duplicate("a", size + 1)
    ]) -- [value]
  end

  defp smaller([]), do: []

  defp smaller(value) when is_list(value) do
    if List.improper?(value) do
      []
    else
      half = div(length(value), 2)
      without = for index <- 0..(length(value) - 1), do: List.delete_at(value, index)

      inside =
        for {element, index} <- Enum.with_index(value),
            smaller <- smaller(element),
            do: List.replace_at(value, index, smaller)

      Enum.uniq([[], Enum.take(value, half), Enum.drop(value, half)] ++ without ++ inside) --
        [value]
    end
  end

  defp smaller(value) when is_tuple(value) do
    for {element, index} <- value |> Tuple.to_list() |> Enum.with_index(),
        smaller <- smaller(element),
        do: put_elem(value, index, smaller)
  end

  defp smaller(value) when is_struct(value), do: []

  defp smaller(value) when is_map(value) do
    without = for key <- Map.keys(value), do: Map.delete(value, key)
    inside = for {key, field} <- value, smaller <- smaller(field), do: %{value | key => smaller}
    without ++ inside
  end

  # A simpler function gives only what this one gives too, so it has the same type.
  defp smaller(value) when is_function(value) do
    case plan_of(value) do
      {arity, {answers, otherwise}} when answers != [] ->
        constant = for {_, value} <- answers, do: {[], {:value, value}}
        fewer = for answer <- answers, do: {List.delete(answers, answer), otherwise}
        Enum.map([{[], otherwise} | constant] ++ fewer, &made(arity, &1))

      _ ->
        []
    end
  end

  defp smaller(_), do: []

  # -- Randomness and literals -------------------------------------------------------------------

  defp uniform(n), do: :rand.uniform(n)
  defp pick(list), do: Enum.at(list, uniform(length(list)) - 1)

  @doc "The literals in the code of several functions."
  @spec all_literals(Program.t(), [Program.function_id()]) :: literals()
  def all_literals(program, functions) do
    functions
    |> Enum.map(&literals(program, &1))
    |> Enum.reduce(@no_literals, &Map.merge(&1, &2, fn _, a, b -> Enum.uniq(b ++ a) end))
  end

  @doc "The literals in the code of a function."
  @spec literals(Program.t(), Program.function_id()) :: literals()
  def literals(program, function) do
    code =
      for {_, patterns, guards, body} <- Program.clauses(program, function) || [],
          do: [patterns, guards, body]

    found = code |> collect([]) |> Enum.uniq() |> Enum.sort()

    %{
      integers: Enum.filter(found, &is_integer/1),
      atoms: Enum.filter(found, &is_atom/1),
      binaries: Enum.filter(found, &is_binary/1),
      others: found
    }
  end

  defp collect({:"::", _, [value, _]}, found), do: collect(value, found)
  defp collect({form, _, arguments}, found) when is_atom(form) and is_atom(arguments), do: found

  defp collect({{:., _, [_, name]}, _, arguments}, found)
       when is_atom(name) and is_list(arguments), do: collect(arguments, found)

  # `:case` and `:<<>>` are names of the form, and nothing that the author wrote.
  defp collect({form, _, arguments}, found) when is_atom(form) and is_list(arguments),
    do: collect(arguments, found)

  defp collect({form, _, arguments}, found) when is_list(arguments),
    do: collect(arguments, collect(form, found))

  defp collect({left, right}, found), do: collect(right, collect(left, found))
  defp collect([head | tail], found), do: collect(tail, collect(head, found))
  defp collect([], found), do: found

  defp collect(literal, found) when is_integer(literal) or is_atom(literal) or is_binary(literal),
    do: [literal | found]

  defp collect(_, found), do: found
end
