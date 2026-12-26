defmodule Sequent.Eval.Call do
  @moduledoc """
  What happens at a call.

  In this order, the first that applies:

    1. All arguments are known, and the function is a pure one of the standard library: the real function is run.
    2. There is a model for it in `Sequent.Primitives`.
    3. Its code is at hand and small: the code is read, as if it stood here.
    4. The call is left as an unknown. It may return anything or not return. If it is pure, equal arguments give
       equal results. If not, it asks the outside world.

  Reading a callee has a budget. When that is used up, everything that was learned in between is dropped and
  the call is left unknown.
  """

  alias Sequent.Calls
  alias Sequent.Eval
  alias Sequent.Identity
  alias Sequent.Library
  alias Sequent.Primitives
  alias Sequent.Primitives.Lists
  alias Sequent.Program
  alias Sequent.Purity
  alias Sequent.Runner
  alias Sequent.State
  alias Sequent.Term
  alias Sequent.Types
  alias Sequent.Types.Form
  alias Sequent.Value

  # Standard library modules whose functions are too long to be read, or work on characters. What is known about them
  # comes from their models and `@spec`s.
  @not_read [
    Base,
    Calendar.ISO,
    Date,
    DateTime,
    Enum,
    Float,
    Inspect,
    Logger,
    MapSet,
    NaiveDateTime,
    Regex,
    String,
    Time,
    URI,
    Version
  ]
  @library_fuel 150

  # Known arguments are given to the real function in these modules. None of them runs code of the project, as long
  # as no argument is a struct or a function.
  @computed [
    Atom,
    Base,
    Bitwise,
    Enum,
    Float,
    Integer,
    Keyword,
    List,
    Map,
    String,
    Tuple,
    :base64,
    :binary,
    :erlang,
    :lists,
    :maps,
    :math,
    :string,
    :unicode
  ]
  # Larger integers and results are not computed while reading.
  @largest_integer Bitwise.bsl(1, 512)
  @largest_result 4_000

  @deepest_nesting 24
  @deepest_recursion 400
  @changes_of_kind 2

  @doc "Calls a function by its name. `side` is the side of the code that makes the call."
  @spec named(State.t(), Program.function_id(), [Value.t()]) :: Eval.result()
  def named(%State{raised: true} = state, _, _), do: {State.nothing(), state}

  def named(state, {side, module, name, arity}, arguments) do
    function = {Program.side_of(state.program, side, module), module, name, arity}

    with :no <- assumed(state, function, arguments),
         :no <- computed(state, function, arguments),
         :no <- modelled(state, function, arguments),
         :no <- code(state, function, arguments) do
      unknown(state, function, arguments)
    end
  end

  @doc "Calls a function that is held in a value."
  @spec value(State.t(), Value.t(), [Value.t()]) :: Eval.result()
  def value(state, %Value{known: {:either, condition, yes, no}}, arguments) do
    State.branch(state, condition, &value(&1, yes, arguments), &value(&1, no, arguments))
  end

  def value(state, %Value{known: {:function, {:fn, clauses, env, written_in}}}, arguments) do
    {side, module, name, arity} = written_in
    [{patterns, _, _} | _] = clauses = Eval.arrows(clauses)

    if length(patterns) == length(arguments) do
      here = %{state | env: env, side: side, module: module, function: {name, arity}}
      {value, after_call} = Eval.clauses(here, clauses, arguments, &never(&1, {:no_clause, :fn}))

      {value,
       %{
         after_call
         | env: state.env,
           side: state.side,
           module: state.module,
           function: state.function,
           line: state.line
       }}
    else
      never(state, :wrong_arity)
    end
  end

  def value(state, %Value{known: {:function, {:capture, {_, _, _, arity} = function}}}, arguments) do
    if arity == length(arguments),
      do: named(state, function, arguments),
      else: never(state, :wrong_arity)
  end

  def value(state, function, arguments) do
    State.branch(
      state,
      if(Value.kind(function) in [nil, :O], do: Types.other?(function, 2), else: false),
      &ask(&1, {:apply, length(arguments)}, [function | arguments], :function_value),
      &never(&1, :not_a_function)
    )
  end

  @doc "Calls a function on a module that is held in a value."
  @spec on_module(State.t(), Value.t(), atom(), [Value.t()]) :: Eval.result()
  def on_module(state, %Value{known: {:literal, module}}, name, arguments)
      when is_atom(module) and module not in [nil, true, false] do
    named(state, {state.side, module, name, length(arguments)}, arguments)
  end

  # No module can be called `nil`, `true` or `false`: the numbers 0 to 2 in `Sequent.State`.
  def on_module(state, module, name, arguments) do
    reserved = for number <- 0..2, do: Term.equal(module.term, {:A, [number]})

    State.branch(
      state,
      Term.all([Value.is(:A, module), Term.negate(Term.any(reserved))]),
      &ask(
        &1,
        {:on_module, name, length(arguments)},
        [module | arguments],
        {:module_value, name}
      ),
      &never(&1, :not_a_module)
    )
  end

  @doc "Reads the code of a function with these arguments, whatever it takes."
  @spec read(State.t(), Program.function_id(), [Value.t()]) :: Eval.result()
  def read(state, {side, module, name, arity} = function, arguments) do
    clauses =
      for {_, patterns, guards, body} <- Program.clauses(state.program, function),
          do: {patterns, guards, body}

    frame = %{
      function: function,
      sizes: Enum.map(arguments, &size/1),
      side: state.side,
      module: state.module,
      line: state.line
    }

    here = %{
      state
      | side: side,
        module: module,
        function: {name, arity},
        env: %{},
        stack: [frame | state.stack]
    }

    # A missing clause is reported at the call, because that is where the argument comes from.
    missing = fn after_clauses ->
      never(
        %{after_clauses | module: state.module, function: state.function, line: state.line},
        {:no_clause, {module, name, arity}}
      )
    end

    {value, done} = Eval.clauses(here, clauses, arguments, missing)

    {value,
     %{
       done
       | side: state.side,
         module: state.module,
         function: state.function,
         env: state.env,
         line: state.line,
         stack: state.stack
     }}
  end

  @doc """
  Reads what a pure function would do with these arguments, without doing it.

  Gives the value and the condition that the function raises. The program goes on as if nothing had happened.
  """
  @spec aside(State.t(), Value.t(), [Value.t()]) :: {Value.t(), Term.t(), State.t()}
  def aside(state, function, arguments) do
    {value, inner} = value(%{state | raised: false, before: false, path: []}, function, arguments)

    {value, inner.raised,
     %{
       inner
       | raised: state.raised,
         before: state.before,
         path: state.path,
         sites: state.sites,
         history: state.history
     }}
  end

  @doc """
  Leaves a call unread: any value, or no return.
  """
  @spec unknown(State.t(), Program.function_id(), [Value.t()]) :: Eval.result()
  def unknown(state, {_, module, name, arity} = function, arguments) do
    {key, state} = key(state, function)

    state =
      state
      |> State.note_unknown({:call, {module, name, arity}})
      |> note_walk(module, name, arguments)

    if pure?(state, function, arguments) do
      {value, raises, state} = State.answer(state, key, arguments)
      state = Lists.failure_facts(state, {module, name, arity}, arguments, raises)

      state =
        if Program.own?(state.program, module),
          do: State.note_call(state, function, arguments, raises),
          else: state

      {value, state} = result_facts(state, function, arguments, value, raises)
      value = known_elements(value, state.program, {module, name}, arguments)
      {value, State.raise_if(state, raises, {:unknown_call, {module, name, arity}})}
    else
      {value, raises, state} = State.effect(state, {:call, key}, arguments)
      {value, state} = State.name_value(state, value)
      {value, state} = result_facts(state, function, arguments, value, raises)
      {value, State.raise_if(state, raises, {:unknown_call, {module, name, arity}})}
    end
  end

  @doc """
  What a function is known by, seen from this state.

  While two versions are compared, an edited function may be assumed to behave the same in both. Then it has one key
  for both, and the assumption is written down.
  """
  @spec key(State.t(), Program.function_id()) :: {term(), State.t()}
  def key(state, {_, module, name, arity} = function) do
    key = Identity.of(state.program, function)

    if not Identity.shared?(state.program, key) and assumed?(state, {module, name, arity}) do
      {{:assumed, module, name, arity},
       %{state | assumed: MapSet.put(state.assumed, {module, name, arity})}}
    else
      {key, state}
    end
  end

  # -- Ways to answer a call ---------------------------------------------------------------------

  # When two versions are compared, a function that is the same in both, or is assumed to be, need not be read.
  defp assumed(%State{settings: %{assume: :nothing}}, _, _), do: :no

  defp assumed(state, {_, module, name, arity} = function, arguments) do
    whole? =
      not read_in_place?(state.settings.assume, {module, name, arity}) and
        Identity.shared?(state.program, Identity.of(state.program, function))

    if whole? or assumed?(state, {module, name, arity}),
      do: unknown(state, function, arguments),
      else: :no
  end

  defp read_in_place?({:only, _}, _), do: true
  defp read_in_place?({:except, open}, function), do: function in open
  defp read_in_place?(_, _), do: false

  defp assumed?(%State{settings: %{assume: :nothing}}, _), do: false
  defp assumed?(%State{settings: %{assume: {:only, function}}}, function), do: true
  defp assumed?(%State{settings: %{assume: {:only, _}}}, _), do: false

  defp assumed?(%State{settings: %{assume: {:except, open}}} = state, function),
    do: function not in open and in_both?(state.program, function)

  defp assumed?(state, function), do: in_both?(state.program, function)

  defp in_both?(program, {module, name, arity}) do
    Program.two_versions?(program, module) and
      Program.defined?(program, {:new, module, name, arity}) and
      Program.defined?(program, {:old, module, name, arity})
  end

  defp computed(state, {_, module, name, arity}, arguments) do
    with true <- module in @computed or {module, name, arity} == {String.Chars, :to_string, 1},
         {:ok, terms} <- Value.literals(arguments),
         :pure <- Library.purity({module, name, arity}),
         true <- Enum.all?(terms, &small?/1) and simple?(module, terms) do
      case Runner.run(fn -> apply(module, name, terms) end,
             reductions: 100_000,
             heap_words: 500_000
           ) do
        {:returned, result} -> known_result(state, result)
        {:raised, :error, _} -> never(state, {:raises, {module, name, arity}})
        {:raised, _, _} -> :no
        :limit -> :no
      end
    else
      _ -> :no
    end
  end

  # Turning a list or a tuple into text can be done by code of the project.
  defp simple?(String.Chars, [term]),
    do: is_atom(term) or is_number(term) or is_binary(term) or term == []

  defp simple?(_, _), do: true

  defp small?(term) when is_integer(term), do: abs(term) < @largest_integer
  defp small?([head | tail]), do: small?(head) and small?(tail)
  defp small?(term) when is_tuple(term), do: term |> Tuple.to_list() |> small?()
  defp small?(term) when is_map(term), do: term |> Map.to_list() |> small?()
  defp small?(_), do: true

  defp known_result(state, result) do
    if :erts_debug.flat_size(result) <= @largest_result and plain?(result),
      do: State.literal(state, result),
      else: :no
  end

  defp plain?([head | tail]), do: plain?(head) and plain?(tail)
  defp plain?(term) when is_tuple(term), do: term |> Tuple.to_list() |> plain?()
  defp plain?(term) when is_map(term), do: term |> Map.to_list() |> plain?()
  defp plain?(term), do: is_number(term) or is_atom(term) or is_binary(term) or term == []

  defp modelled(state, {_, module, name, arity}, arguments) do
    case Primitives.call(state, {module, name, arity}, arguments) do
      nil -> :no
      result -> result
    end
  end

  defp code(state, {_, module, _, _} = function, arguments) do
    if module in @not_read or function in state.too_big or
         not (state.settings.read_packages or Program.own?(state.program, module)) or
         not Program.defined?(state.program, function) or
         deep?(state, function, arguments),
       do: :no,
       else: attempt(state, function, arguments)
  end

  # Recursion is followed only while one of the arguments gets smaller, as far as it is known. A function that calls
  # itself with another kind of argument is followed too, but not without end.
  defp deep?(state, function, arguments) do
    case for %{function: ^function, sizes: sizes} <- state.stack, do: sizes do
      [] ->
        length(state.stack) > @deepest_nesting

      [before | _] = earlier ->
        pairs = arguments |> Enum.map(&size/1) |> Enum.zip(before)
        smaller? = Enum.any?(pairs, fn {{_, now}, {_, before}} -> now < before end)
        other_kind? = Enum.any?(pairs, fn {{now, _}, {before, _}} -> now not in [nil, before] end)

        length(state.stack) > @deepest_recursion or
          not (smaller? or (other_kind? and length(earlier) <= @changes_of_kind))
    end
  end

  defp size(value), do: {Value.kind(value), Value.weight(value)}

  defp attempt(state, {_, module, _, _} = function, arguments) do
    full = if Library.standard?(module), do: @library_fuel, else: state.settings.call_fuel
    budget = min(full, state.fuel)

    try do
      {value, done} = read(%{state | fuel: budget}, function, arguments)
      {value, %{done | fuel: state.fuel - budget + done.fuel}}
    catch
      {:sequent, :out_of_fuel} when state.fuel > 1 ->
        too_big = if budget == full, do: MapSet.put(state.too_big, function), else: state.too_big

        unknown(
          %{state | fuel: max(state.fuel - div(budget, 2), 0), too_big: too_big},
          function,
          arguments
        )
    end
  end

  # -- Unknown calls -----------------------------------------------------------------------------

  defp ask(state, key, values, what) do
    {value, raises, state} = state |> State.note_unknown(what) |> State.effect(key, values)
    {value, state} = State.name_value(state, value)
    {value, State.raise_if(state, raises, {:unknown, what})}
  end

  defp never(state, reason), do: {State.nothing(), State.raise_if(state, true, reason)}

  # A library function that calls the function it is given has that function's effects.
  defp pure?(state, {_, module, name, arity} = function, arguments) do
    Purity.pure?(state.program, function) and
      state.program
      |> Calls.function_positions({module, name, arity})
      |> Enum.all?(&harmless?(state, Enum.at(arguments, &1)))
  end

  defp harmless?(_, %Value{known: {:literal, order}})
       when order in [:asc, :desc, nil, true, false], do: true

  # A module that says how to compare, as in `Enum.sort(dates, Date)`.
  defp harmless?(state, %Value{known: {:literal, module}}) when is_atom(module) do
    Purity.pure?(state.program, {state.side, module, :compare, 2})
  end

  defp harmless?(state, %Value{known: {:tuple, [_, module]}}), do: harmless?(state, module)
  defp harmless?(state, value), do: Eval.pure_function?(state, value)

  # Walking a value is assumed to have no effects of its own. That is said when the value is not known to be a list.
  defp note_walk(state, module, name, [value | _]) when module in [Enum, Map, MapSet, Keyword] do
    if module == Enum and Value.kind(value) == nil and not match?({:list_of, _}, value.known),
      do: %{state | walks: MapSet.put(state.walks, {{module, name}, State.position(state)})},
      else: state
  end

  defp note_walk(state, _, _, _), do: state

  # -- What is known about the result ------------------------------------------------------------

  # These give a list that is empty exactly when the first list is.
  @same_length [
    {Enum, :map, 2},
    {Enum, :reverse, 1},
    {Enum, :sort, 1},
    {Enum, :sort, 2},
    {Enum, :sort_by, 2},
    {Enum, :with_index, 1},
    {:lists, :map, 2},
    {:lists, :reverse, 1},
    {:lists, :sort, 1}
  ]

  # What the `@spec` says about the result, for arguments that fit it.
  defp result_facts(state, {_, module, name, arity} = function, arguments, value, raises) do
    state =
      same_length(
        state,
        {module, name, arity},
        List.last(list_first(module, arguments)),
        value,
        raises
      )

    cond do
      Library.trusted_spec?({module, name, arity}) ->
        spec_facts(state, function, arguments, value, raises)

      not state.settings.trust_specs or Program.signatures(state.program, function) == [] ->
        {value, state}

      true ->
        %{state | trusted: MapSet.put(state.trusted, function)}
        |> spec_facts(function, arguments, value, raises)
        |> then(fn {value, state} -> {value, returning(state, function, arguments, raises)} end)
    end
  end

  # The function that is being asked about is never taken to return: that would be going round in a circle.
  defp returning(state, function, arguments, raises) do
    if state.settings.trust_ends and function != List.last(state.stack)[:function] do
      state = %{state | ends: MapSet.put(state.ends, function)}
      {side, module, _, _} = function

      state.program
      |> Program.signatures(function)
      |> Enum.reduce(state, fn {types, _, bounds}, state ->
        {fits, state} = arguments_fit(state, types, arguments, Form.scope(side, module, bounds))
        State.fact(state, Term.any([Term.negate(fits), Term.negate(raises)]))
      end)
    else
      state
    end
  end

  defp spec_facts(state, {side, module, _, _} = function, arguments, value, raises) do
    signatures = Program.signatures(state.program, function)

    {fits, state} =
      Enum.map_reduce(signatures, state, fn {types, result, bounds}, state ->
        scope = Form.scope(side, module, bounds)
        {fits, state} = arguments_fit(state, types, arguments, scope)
        {returns, state} = Types.assume(state, {result, scope}, value)
        {fits, State.fact(state, Term.any([raises, Term.negate(fits), returns]))}
      end)

    with [{_, result, bounds}] <- signatures,
         true <- State.known?(state, hd(fits)),
         %{known: {kind, _} = known} when kind in [:list_of, :map_of] <-
           Types.typed(state.program, {result, Form.scope(side, module, bounds)}, value.term) do
      {%{value | known: known}, state}
    else
      _ -> {value, state}
    end
  end

  @doc "The condition that arguments fit their declared types. It can be false for some that do."
  @spec arguments_fit(State.t(), [Form.type()], [Value.t()], Form.scope()) ::
          {Term.t(), State.t()}
  def arguments_fit(state, types, arguments, scope) do
    {conditions, state} =
      types
      |> Enum.zip(arguments)
      |> Enum.map_reduce(state, fn {type, argument}, state ->
        {condition, _, state} = Types.require(state, {type, scope}, argument)
        {condition, state}
      end)

    {Term.all(conditions), state}
  end

  # The result of these has only elements of the list, so it has the same declared type.
  @same_elements [
    :dedup,
    :drop,
    :drop_while,
    :filter,
    :reject,
    :reverse,
    :sort,
    :sort_by,
    :take,
    :take_while,
    :uniq,
    :uniq_by
  ]

  defp known_elements(value, _, {Enum, name}, [%Value{known: {:list_of, _} = known} | _])
       when name in @same_elements,
       do: %{value | known: known}

  # `map` gives a list of what the function returned, and `flat_map` joins the lists that it returned.
  defp known_elements(value, _, {module, name}, arguments)
       when {module, name} in [
              {Enum, :map},
              {:lists, :map},
              {Enum, :flat_map},
              {:lists, :flatmap}
            ] do
    [collection, function] = if module == Enum, do: arguments, else: Enum.reverse(arguments)
    how = if name == :map, do: :each, else: :joined
    %{value | known: {:list_of, {:form, {:made, how, collection, function}}}}
  end

  # The same for the keys, the values and the pairs of a map.
  defp known_elements(value, program, {module, name}, [map | _])
       when module in [Map, :maps, Enum] and name in [:keys, :values, :to_list] do
    case {name, Types.pair(program, map)} do
      {_, nil} -> value
      {:keys, {key, _}} -> %{value | known: {:list_of, key}}
      {:values, {_, type}} -> %{value | known: {:list_of, type}}
      {:to_list, {key, type}} -> %{value | known: {:list_of, {:form, {:tuple, [key, type]}}}}
    end
  end

  defp known_elements(value, _, _, _), do: value

  # `Enum` takes the list first, `:lists` takes it last.
  defp list_first(Enum, [list | _]), do: [list]
  defp list_first(_, arguments), do: arguments

  defp same_length(state, function, %Value{} = list, value, raises)
       when function in @same_length do
    is_list = Term.any([Value.is(:N, list), Value.is(:C, list)])
    same = Term.equal(Value.is(:N, value), Value.is(:N, list))
    State.fact(state, Term.any([raises, Term.negate(is_list), same]))
  end

  defp same_length(state, _, _, _, _), do: state
end
