defmodule Sequent.Eval.Call do
  @moduledoc """
  What happens at a call.

  In this order, the first that applies:

    1. All arguments are known, and the function is a pure one of the standard library: the real function is run.
    2. A proof by induction is under way, and the function calls itself: the call is an unknown with an equation.
    3. There is a model for it in `Sequent.Primitives`.
    4. Its code is at hand and small: the code is read, as if it stood here.
    5. The call is left as an unknown. It may return anything or not return. If it is pure, equal arguments give
       equal results. If not, it asks the outside world.

  Reading a callee has a budget. When that is used up, everything that was learned in between is dropped and
  the call is left unknown.

  Before all that comes the `@requires` of the function. A call that may break it is a place where the claim may fail.
  """

  alias Sequent.Calls
  alias Sequent.Contract
  alias Sequent.Eval
  alias Sequent.Eval.Handed
  alias Sequent.Identity
  alias Sequent.Library
  alias Sequent.Longhand
  alias Sequent.Models
  alias Sequent.Primitives
  alias Sequent.Primitives.Neutral
  alias Sequent.Primitives.Patterns
  alias Sequent.Primitives.Ranges
  alias Sequent.Primitives.Walks
  alias Sequent.Program
  alias Sequent.Protocols
  alias Sequent.Purity
  alias Sequent.Purity.Passed
  alias Sequent.Reads
  alias Sequent.Returning
  alias Sequent.Runner
  alias Sequent.Shapes
  alias Sequent.Size
  alias Sequent.State
  alias Sequent.Term
  alias Sequent.Types
  alias Sequent.Types.Form
  alias Sequent.Types.Generic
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
  # The first four choose which arguments of the longer form are left out: an order, or what to do with an empty list. The others do
  # one thing to the map inside, see `Sequent.Primitives.Sets`.
  @read [
    {Enum, :max, 2},
    {Enum, :max_by, 3},
    {Enum, :min, 2},
    {Enum, :min_by, 3},
    {MapSet, :delete, 2},
    {MapSet, :equal?, 2},
    {MapSet, :member?, 2},
    {MapSet, :new, 0},
    {MapSet, :put, 2},
    {MapSet, :size, 1}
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

  # Steps for one equation, and how often a call is looked at twice because an argument is one of two values.
  @equation_fuel 1_500
  @most_shapes 3

  @deepest_nesting 24
  @deepest_recursion 400
  @changes_of_kind 2

  @doc "Calls a function whose module is named in the code. That does not reach a private one."
  @spec remote(State.t(), Program.function_id(), [Value.t()]) :: Eval.result()
  def remote(state, {_, module, name, arity} = function, arguments) do
    if Program.absent?(state.program, function),
      do: never(state, {:absent, {module, name, arity}}),
      else: named(state, function, arguments)
  end

  @doc """
  Calls a function by its name, whether it is public or not. `side` is the side of the code that makes the call.
  """
  @spec named(State.t(), Program.function_id(), [Value.t()]) :: Eval.result()
  def named(%State{raised: true} = state, _, _), do: {State.nothing(), state}

  def named(state, {side, module, name, arity}, arguments) do
    function = {Program.side_of(state.program, side, module), module, name, arity}
    state = broken_contract(state, function, arguments)

    cond do
      state.raised == true -> {State.nothing(), state}
      model = model(state, function) -> by_model(state, function, model, arguments)
      true -> call(state, function, arguments)
    end
  end

  # Where a condition on the way here says that the `@requires` holds, there is nothing to report. What is known about "raised"
  # stays complete all the same, because facts about this call count in every branch.
  defp broken_contract(state, {_, module, name, arity} = function, arguments) do
    {holds, name_of_it, state} = required(state, function, arguments)
    broken = Term.negate(name_of_it)
    after_call = State.raise_if(state, broken, {:callee_requires, {module, name, arity}})

    if State.known_here?(state, holds) or State.known_here?(state, name_of_it),
      do: %{after_call | sites: state.sites},
      else: after_call
  end

  # The project says what this function gives, see `Sequent.Modelled`. Inside of the model it is the real one, and so it is while
  # its own code is read.
  defp model(state, {_, module, name, arity} = function) do
    with {_, _, _, _} = model <- Program.model(state.program, {module, name, arity}),
         false <- Enum.any?(state.stack, &(&1.function in [function, model])),
         do: model,
         else: (_ -> nil)
  end

  # What the standard library gives for known values is known without a model.
  defp by_model(state, {_, module, name, arity} = function, model, arguments) do
    with :no <- computed(state, function, arguments) do
      walk = {{:model, {module, name, arity}, mfa(model)}, nil}
      call(%{state | walks: MapSet.put(state.walks, walk)}, model, arguments)
    end
  end

  defp call(state, function, arguments) do
    with :no <- longhand(state, function, arguments),
         :no <- assumed(state, function, arguments),
         :no <- computed(state, function, arguments),
         :no <- equation(state, function, arguments),
         :no <- implemented(state, function, arguments),
         :no <- modelled(state, function, arguments),
         :no <- code(state, function, arguments) do
      unknown(state, function, arguments)
    end
  end

  # The long form calls a given function at other moments, so this is only right when it has no effects. Where a step of the short
  # form is read, nothing else is needed.
  defp longhand(%State{settings: %{longhand: false}}, _, _), do: :no

  defp longhand(state, {side, module, name, arity} = function, arguments) do
    long = Longhand.for({module, name, arity})

    if long != nil and not Enum.any?(state.stack, &(&1.function == long_id(side, long))) and
         not (state.settings.equations and Models.for({module, name, arity}) != nil) and
         pure?(state, function, arguments),
       do: read(state, long_id(side, long), arguments),
       else: :no
  end

  defp long_id(side, {module, name, arity}), do: {side, module, name, arity}

  @doc """
  Has the recursive functions in a condition read where it matters for the calls that a function makes to itself.

  When a sorted list is not empty, its rest is sorted. That follows from the function that says what "sorted" means, but
  only if it is read for the whole list and for the rest. So its equation is given for both. This needs a state with the
  setting `:equations`.
  """
  @spec follow(State.t(), Program.function_id(), [Value.t()]) :: State.t()
  def follow(state, function, arguments) do
    {_, read} = read(state, function, arguments)
    own = for %{function: ^function} = call <- read.calls, value <- call.arguments, do: value
    put_in(state.equations.split, MapSet.new(arguments ++ own, & &1.term))
  end

  @doc "The condition that a function's `@requires` holds for these arguments."
  @spec allowed(State.t(), Program.function_id(), [Value.t()]) :: {Term.t(), State.t()}
  def allowed(state, function, arguments),
    do: state |> required(function, arguments) |> unless_known()

  defp required(state, {_, module, name, arity} = function, arguments) do
    conditions =
      if Program.own?(state.program, module),
        do: Contract.of(state.program, function, :requires),
        else: []

    functions = Enum.map(conditions, & &1.function)
    condition(state, functions, arguments, {:call, {module, name, arity}}, true)
  end

  @doc """
  The condition that each of some functions returns exactly `true` for these arguments. `what` is named when that is not
  followed. When it matters only under some condition, that is `known` while it is read.
  """
  @spec all_true(State.t(), [Program.function_id()], [Value.t()], term(), Term.t()) ::
          {Term.t(), State.t()}
  def all_true(state, functions, arguments, what, known \\ true),
    do: state |> condition(functions, arguments, what, known) |> unless_known()

  # It may have been said already. The name would hide that.
  defp unless_known({holds, name, state}),
    do: {if(State.known?(state, holds), do: true, else: name), state}

  # The condition as it was read, and its name.
  defp condition(state, [], _, _, _), do: {true, true, state}

  defp condition(state, functions, arguments, what, known) do
    key = {functions, Enum.map(arguments, & &1.term), known}

    case state.equations.conditions do
      %{^key => {holds, name}} ->
        {holds, name, state}

      _ ->
        {holds, state} =
          if Enum.any?(state.stack, &(&1.function in functions)),
            # A condition that asks for itself.
            do: State.unknown_condition(state, what),
            else: read_conditions(state, functions, arguments, known)

        {name, state} = State.name(state, holds, :Bool)
        {holds, name, put_in(state.equations.conditions[key], {holds, name})}
    end
  end

  defp read_conditions(state, functions, arguments, known) do
    {yes, state} = State.literal(state, true)

    {conditions, state} =
      Enum.map_reduce(functions, state, fn function, state ->
        {value, raised, state} = State.apart(state, &read(&1, function, arguments), known)
        {Term.all([Term.negate(raised), Value.same(value, yes)]), state}
      end)

    {Term.all(conditions), state}
  end

  @doc "Calls a function that is held in a value."
  @spec value(State.t(), Value.t(), [Value.t()]) :: Eval.result()
  def value(state, %Value{known: {:either, condition, yes, no}}, arguments) do
    State.branch(state, condition, &value(&1, yes, arguments), &value(&1, no, arguments))
  end

  def value(state, %Value{known: {:function, {:fn, clauses, env, written_in}}}, arguments) do
    {side, module, name, arity} = written_in
    [{_, patterns, _, _} | _] = clauses = Eval.arrows(clauses)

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

  def value(state, %Value{known: {:function, {:absent, {_, _, arity} = function}}}, arguments) do
    never(state, if(arity == length(arguments), do: {:absent, function}, else: :wrong_arity))
  end

  # A function that a law speaks about in general.
  def value(state, %Value{known: {:function, {:given, types, result}}} = function, arguments) do
    if length(types) == length(arguments) do
      key = {:given, length(types)}
      state = Handed.over(state, nil, arguments)
      {value, raises, state} = State.answer(state, key, [function | arguments])
      {fits, state} = fits(state, types, arguments)
      {allowed, state} = Types.assume(state, result, value)
      state = State.fact(state, Term.any([Term.negate(fits), Term.negate(raises)]))
      state = State.fact(state, Term.any([Term.negate(fits), allowed]))
      typed = Types.typed(state.program, result, value.term)
      value = if State.known?(state, fits), do: typed, else: value
      {value, State.raise_if(state, raises, {:unknown, :function_value})}
    else
      never(state, :wrong_arity)
    end
  end

  def value(state, function, arguments) do
    State.branch(
      state,
      if(Value.kind(function) in [nil, :O], do: Types.other?(function, 2), else: false),
      &unknown_value(&1, function, arguments),
      &never(&1, :not_a_function)
    )
  end

  # Of a function that nobody has the code of, there may still be a type.
  defp unknown_value(state, function, arguments) do
    {value, state} =
      ask(state, {:apply, length(arguments)}, [function | arguments], :function_value)

    # There may be no value, because this call or something before it did not return.
    none = state.raised

    state
    |> Types.promises(function, length(arguments))
    |> Enum.reduce({value, state}, fn {has_type, types, result}, {value, state} ->
      {fits, state} = fits(state, types, arguments)
      {allowed, state} = Types.assume(state, result, value)

      state =
        State.fact(state, Term.any([Term.negate(has_type), Term.negate(fits), none, allowed]))

      if value.known == nil and State.known?(state, Term.all([has_type, fits])),
        do: {Types.typed(state.program, result, value.term), state},
        else: {value, state}
    end)
  end

  @doc "Calls a function on a module that is held in a value."
  @spec on_module(State.t(), Value.t(), atom(), [Value.t()]) :: Eval.result()
  def on_module(state, %Value{known: {:literal, module}}, name, arguments)
      when is_atom(module) and module not in [nil, true, false] do
    remote(state, {state.side, module, name, length(arguments)}, arguments)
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
  def read(state, function, arguments),
    do: read(state, function, arguments, Program.clauses(state.program, function))

  @doc "Reads these clauses as if they were the code of the function."
  @spec read(State.t(), Program.function_id(), [Value.t()], [Sequent.Reader.clause()]) ::
          Eval.result()
  def read(state, {side, module, name, arity} = function, arguments, clauses) do
    frame = %{
      function: function,
      arguments: Enum.map(arguments, & &1.term),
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
  def aside(state, function, arguments), do: State.apart(state, &value(&1, function, arguments))

  @doc """
  Leaves a call unread: any value, or no return.
  """
  @spec unknown(State.t(), Program.function_id(), [Value.t()]) :: Eval.result()
  def unknown(state, {_, module, name, arity} = function, arguments) do
    if pure?(state, function, arguments) do
      {value, raises, state} = pure_unknown(state, function, arguments)
      {value, State.raise_if(state, raises, {:unknown_call, as_written(state, function)})}
    else
      {key, state} =
        state
        |> Handed.over(function, arguments)
        |> note_unread(function, arguments)
        |> key(function)

      {value, raises, state} =
        if Library.purity({module, name, arity}) == :new,
          do: State.new_thing(state, key, arguments),
          else: State.effect(state, {:call, key}, arguments)

      {value, state} = State.name_value(state, value)
      {value, state} = result_facts(state, function, arguments, value, raises)
      {value, State.raise_if(state, raises, {:unknown_call, as_written(state, function)})}
    end
  end

  defp note_unread(state, {_, module, name, _} = function, arguments) do
    state
    |> State.note_unknown({:call, as_written(state, function)})
    |> note_walk(module, name, arguments)
  end

  # Who writes `String.split(text, ",")` does not want to read about `String.split/3`. See `only_defaults?/2`.
  defp as_written(%{module: module, function: {name, arity}}, {_, module, name, _})
       when module in @not_read,
       do: {module, name, arity}

  defp as_written(_, {_, module, name, arity}), do: {module, name, arity}

  defp pure_unknown(state, {_, module, name, arity} = function, arguments) do
    {key, state} =
      state
      |> Handed.over(function, arguments)
      |> note_unread(function, arguments)
      |> key(function)

    {looked_at, state} =
      if Library.only_matches?({module, name, arity}),
        do: Enum.map_reduce(arguments, state, &State.alike(&2, &1)),
        else: {arguments, state}

    {value, raises, state} = State.answer(state, key, looked_at)
    state = Walks.failure(state, {module, name, arity}, arguments, raises)

    state =
      if state.settings.equations or Program.own?(state.program, module),
        do: State.note_call(state, function, arguments, raises),
        else: state

    {value, state} = result_facts(state, function, arguments, value, raises)
    state = Walks.fold(state, {module, name, arity}, arguments, value, raises)
    {value, state} = Walks.result(state, {module, name, arity}, arguments, value, raises)
    {value, state} = Patterns.result(state, {module, name, arity}, arguments, value, raises)
    {value, raises, state}
  end

  # -- Equations ---------------------------------------------------------------------------------

  # A function that calls itself is an unknown: a value, and whether it returns. Where the shape of an argument is known,
  # its code is read once, and an equation says that this is what the unknown gives. "Does not return" is one of the things
  # that an unknown can do, so the equation of a function that runs forever is true as well, and says nothing.
  defp equation(%State{settings: %{equations: false}}, _, _), do: :no

  defp equation(state, function, arguments) do
    with {:ok, definition} <- definition(state, function),
         false <- Ranges.counted?(state, function, arguments),
         true <- pure?(state, function, arguments) do
      by_shape(state, {function, definition}, arguments, @most_shapes)
    else
      _ -> :no
    end
  end

  # An argument that is one of two values is looked at twice, because each of them may have a shape.
  defp by_shape(state, functions, arguments, left) do
    either = Enum.find_index(arguments, &(left > 0 and shapes?(&1)))

    if either do
      %{known: {:either, condition, yes, no}} = Enum.at(arguments, either)
      ask = &by_shape(&1, functions, List.replace_at(arguments, either, &2), left - 1)
      State.branch(state, condition, &ask.(&1, yes), &ask.(&1, no))
    else
      equation_for(state, functions, arguments)
    end
  end

  defp shapes?(%Value{known: {:either, _, yes, no}}), do: shape?(yes) or shape?(no)
  defp shapes?(_), do: false
  defp shape?(value), do: Value.kind(value) != nil or shapes?(value)

  defp equation_for(state, {function, definition}, arguments) do
    key = {function, Enum.map(arguments, & &1.term)}

    case state.equations.read do
      %{^key => %{value: value, raises: raises}} ->
        {value, raise_unknown(state, function, raises)}

      _ ->
        {value, raises, state} = pure_unknown(state, function, arguments)
        decisive = decisive(state, definition, arguments)
        lists = for at <- Shapes.lists(state.program, definition), do: Enum.at(arguments, at)

        entry = %{
          value: value,
          raises: raises,
          arguments: arguments,
          decisive: decisive,
          lists: lists
        }

        state = put_equation(state, key, entry)

        {value, state} =
          if split?(state, definition, arguments, decisive),
            do: read_once(state, {function, definition}, arguments, entry),
            else: {value, state}

        {value, raise_unknown(state, function, raises)}
    end
  end

  defp raise_unknown(state, {_, module, name, arity}, raises),
    do: State.raise_if(state, raises, {:unknown_call, {module, name, arity}})

  defp put_equation(state, key, result), do: put_in(state.equations.read[key], result)

  # Where one step of the function is written: a model for a library function, or its own code. `Access.get/3` reaches itself
  # only through the text of an error message, and `Sequent.Primitives` says what it does.
  defp definition(state, {side, module, name, arity} = function) do
    case Models.for({module, name, arity}) do
      {model, model_name, arity} ->
        {:ok, {side, model, model_name, arity}}

      nil ->
        if module not in @not_read and module != Access and
             Program.defined?(state.program, function) and
             Calls.recursive?(state.program, function),
           do: {:ok, function},
           else: :no
    end
  end

  # An equation is used where an argument has a shape, or where all shapes of a value are looked at. Only those arguments count
  # on which the function decides what to do. Inside of itself a function is read again only while an argument gets smaller, or
  # when an argument that has changed is such a value.
  defp split?(state, definition, arguments, decisive) do
    within = Enum.find(state.stack, &(&1.function == definition))
    terms = Enum.map(arguments, & &1.term)

    shallow? = length(state.stack) <= @deepest_nesting

    cond do
      within == nil ->
        shallow? and
          Enum.any?(decisive, &(&1.term in state.equations.split or Value.kind(&1) != nil))

      shallow? and Enum.any?(terms -- within.arguments, &(&1 in state.equations.split)) ->
        true

      # A loop over known data ends by itself, so it may go deeper.
      true ->
        not deep?(state, definition, arguments)
    end
  end

  defp decisive(state, definition, arguments) do
    for at <- Shapes.decisive(state.program, definition), do: Enum.at(arguments, at)
  end

  # The code is read as if the call stood alone, because the equation holds wherever the call stands.
  defp read_once(state, {function, definition}, arguments, entry) do
    %{value: value, raises: raises} = entry
    fuel = min(state.fuel, @equation_fuel)

    {read, raised, inner} =
      State.apart(%{state | fuel: fuel, calls: []}, &read(&1, definition, arguments))

    {read, inner} = State.name_value(inner, read)
    own = for %{function: ^function} = call <- inner.calls, do: call.arguments
    unfolded = %{function: function, arguments: arguments, calls: own}

    state =
      %{
        inner
        | fuel: state.fuel - fuel + inner.fuel,
          calls: state.calls,
          equations: Map.update!(inner.equations, :unfolded, &[unfolded | &1])
      }
      |> State.note_calls(inner.calls)
      |> State.fact(Term.equal(raises, raised))
      |> State.fact(Term.any([raises, Term.equal(value.term, read.term)]))

    state = State.note_same(state, value, read)
    value = if read.known, do: %{value | known: read.known}, else: value
    key = {function, Enum.map(arguments, & &1.term)}
    {value, put_equation(state, key, %{entry | value: value})}
  catch
    {:sequent, :out_of_fuel} when state.fuel > 1 ->
      {entry.value, %{state | fuel: max(state.fuel - @equation_fuel, 0)}}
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
         true <- Enum.all?(terms, &small?/1) and simple?(module, terms),
         false <- Neutral.depends?({module, name, arity}, terms) do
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
    if Size.within?(result, @largest_result) and plain?(result),
      do: State.literal(state, result),
      else: :no
  end

  defp plain?([head | tail]), do: plain?(head) and plain?(tail)
  defp plain?(term) when is_tuple(term), do: term |> Tuple.to_list() |> plain?()
  defp plain?(term) when is_map(term), do: term |> Map.to_list() |> plain?()
  defp plain?(term), do: is_number(term) or is_atom(term) or is_binary(term) or term == []

  # A function of a protocol, called for a struct. For protocols of the project, `Sequent.Protocols` says more.
  defp implemented(state, function, [value | _] = arguments) do
    with struct when struct != nil <- Types.struct_of(state.program, value),
         found when found != nil <- Protocols.implementation(state.program, function, struct),
         do: named(state, found, arguments),
         else: (_ -> :no)
  end

  defp implemented(_, _, _), do: :no

  defp modelled(state, {_, module, name, arity}, arguments) do
    case Primitives.call(state, {module, name, arity}, arguments) do
      nil -> :no
      result -> result
    end
  end

  defp code(state, {_, module, name, arity} = function, arguments) do
    skipped? = module in @not_read and {module, name, arity} not in @read

    if (skipped? and not only_defaults?(state, function)) or function in state.too_big or
         not (state.settings.read_packages or Program.own?(state.program, module)) or
         not Program.defined?(state.program, function) or
         deep?(state, function, arguments),
       do: :no,
       else: attempt(state, function, arguments)
  end

  # `String.split/2` has no `@spec`. All it does is to call `String.split/3`, which has one.
  defp only_defaults?(state, function) do
    match?(
      [{_, _, [], {:super, [{:super, _}, {:default, true} | _], _}}],
      Program.clauses(state.program, function)
    )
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
      done = %{done | fuel: state.fuel - budget + done.fuel}
      done = returned(done, state.raised, function, arguments)

      # Where something in the code was not understood, the `@spec` can say more about the result than the code.
      if done.unknowns == state.unknowns or done.raised == true,
        do: {value, done},
        else: believed(done, function, arguments, value)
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
    {value, raises, state} =
      state |> Handed.over(nil, values) |> State.note_unknown(what) |> State.effect(key, values)

    {value, state} = State.name_value(state, value)
    {value, State.raise_if(state, raises, {:unknown, what})}
  end

  defp never(state, reason), do: {State.nothing(), State.raise_if(state, true, reason)}

  # A function that calls the function it is given has that function's effects.
  defp pure?(state, {_, module, name, arity} = function, arguments) do
    positions =
      cond do
        Purity.taken_as_pure?(state.program, function) ->
          Calls.function_positions(state.program, {module, name, arity})

        Enum.any?(arguments, &match?({:function, _}, &1.known)) ->
          Passed.positions(state.program, function)

        true ->
          nil
      end

    positions != nil and Enum.all?(positions, &harmless?(state, Enum.at(arguments, &1)))
  end

  defp harmless?(_, %Value{known: {:literal, order}})
       when order in [:asc, :desc, nil, true, false], do: true

  # A module that says how to compare, as in `Enum.sort(dates, Date)`.
  defp harmless?(state, %Value{known: {:literal, module}}) when is_atom(module) do
    Purity.taken_as_pure?(state.program, {state.side, module, :compare, 2})
  end

  defp harmless?(state, %Value{known: {:tuple, [_, module]}}), do: harmless?(state, module)

  # A number cannot be called, as the one in `Enum.with_index(list, 1)`.
  defp harmless?(state, value),
    do: Value.kind(value) == :I or Eval.pure_function?(state, value)

  # Walking a value is assumed to have no effects of its own. That is said when the value is not known to be a list. In a
  # model it is a list, or it was said before.
  defp note_walk(%State{module: Models} = state, _, _, _), do: state

  defp note_walk(state, module, name, [value | _] = arguments)
       when module in [Enum, Map, MapSet, Keyword] do
    if module == Enum and not walked?(state, value) do
      walk = {{module, name, length(arguments)}, State.position(state)}
      %{state | walks: MapSet.put(state.walks, walk)}
    else
      state
    end
  end

  defp note_walk(state, _, _, _), do: state

  # `Enum` goes through a list by itself, and through something else as that says. A struct is always something else.
  defp walked?(_, %Value{known: {:list_of, _}}), do: true

  defp walked?(state, %Value{known: {:either, _, yes, no}} = value),
    do: (walked?(state, yes) and walked?(state, no)) or list?(state, value)

  defp walked?(state, value), do: Value.kind(value) != nil or list?(state, value)
  defp list?(state, value), do: State.known_here?(state, Primitives.list?(value))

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

    state = known_to_return(state, function, arguments, raises)

    {value, state} =
      case extra_signature(state, {module, name, arity}, arguments) do
        nil -> {value, state}
        signature -> spec_facts(state, function, [signature], arguments, {value, raises})
      end

    cond do
      trusted_library?({module, name, arity}) ->
        signatures = Program.signatures(state.program, function)
        spec_facts(state, function, signatures, arguments, {value, raises})

      not state.settings.trust_specs or function in state.settings.distrusted_specs or
        not Program.own?(state.program, module) or
          Program.signatures(state.program, function) == [] ->
        {value, state}

      true ->
        signatures = Program.signatures(state.program, function)

        %{state | trusted: MapSet.put(state.trusted, function)}
        |> spec_facts(function, signatures, arguments, {value, raises})
        |> then(fn {value, state} ->
          generic_facts(state, function, signatures, arguments, {value, raises})
        end)
        |> then(fn {value, state} -> {value, returning(state, function, arguments, raises)} end)
        |> then(fn {value, state} ->
          {value, ensured(state, function, arguments, value, raises)}
        end)
    end
  end

  defp believed(state, {_, module, _, _} = function, arguments, value) do
    own? = Program.own?(state.program, module)

    with [_ | _] = signatures <- believable(state, function, arguments, own?),
         [_ | _] = open <-
           if(own?, do: open_parts(value, state.raised), else: [{value, state.raised}]) do
      state = if own?, do: %{state | trusted: MapSet.put(state.trusted, function)}, else: state
      {sure?, state} = said(state, function, signatures, arguments, open)
      {if(sure?, do: shaped(state, function, signatures, value), else: value), state}
    else
      _ -> {value, state}
    end
  end

  defp believable(state, function, _, true) do
    if state.settings.trust_specs and function not in state.settings.distrusted_specs,
      do: Program.signatures(state.program, function),
      else: []
  end

  defp believable(state, {_, module, name, arity} = function, arguments, false) do
    own =
      if trusted_library?({module, name, arity}),
        do: Program.signatures(state.program, function),
        else: []

    List.wrap(extra_signature(state, {module, name, arity}, arguments)) ++ own
  end

  # A `@spec` that holds in addition to the one of the library.
  defp extra_signature(state, function, arguments),
    do: Patterns.signature(state, function, arguments) || Returning.signature(function)

  # For both lists, tests compare what the functions return with their `@spec`s.
  defp trusted_library?(function),
    do: Library.trusted_spec?(function) or Returning.always?(function)

  # The parts of a result that nothing is known about, each with the condition that it is not the result. What is known stays
  # as it is. If it breaks the `@spec`, that must not be hidden. A library function keeps its `@spec`, so there all of it counts.
  defp open_parts(%Value{known: {:either, condition, yes, no}}, unless) do
    open_parts(yes, Term.any([unless, Term.negate(condition)])) ++
      open_parts(no, Term.any([unless, condition]))
  end

  defp open_parts(%Value{known: nil} = value, unless), do: [{value, unless}]
  defp open_parts(_, _), do: []

  # What a general `@spec` says for the types that these arguments have.
  defp generic_facts(state, function, [signature], arguments, {value, raises}) do
    with true <- state.settings.generic_specs,
         [_ | _] = instance <- Generic.instance(state.program, signature, arguments),
         id = {function, instance},
         true <- id not in state.settings.distrusted_specs do
      %{state | trusted: MapSet.put(state.trusted, id)}
      |> spec_facts(
        function,
        [Generic.signature(signature, instance)],
        arguments,
        {value, raises}
      )
    else
      _ -> {value, state}
    end
  end

  defp generic_facts(state, _, _, _, {value, _}), do: {value, state}

  # The code of a library function was read, and something in it may raise as far as we can see. If the function is known to
  # return, it does not. In a branch that is not taken nothing is raised, so this holds there as well.
  defp returned(%{raised: raised} = state, raised, _, _), do: state

  defp returned(state, before, function, arguments),
    do: known_to_return(state, function, arguments, Term.all([Term.negate(before), state.raised]))

  # A library function on the list in `Sequent.Returning` returns for arguments that fit.
  defp known_to_return(state, {_, module, name, arity} = function, arguments, raises) do
    own =
      if Returning.always?({module, name, arity}),
        do: Program.signatures(state.program, function),
        else: []

    extra =
      if Patterns.gives_up?(state, {module, name, arity}, arguments),
        do: [],
        else: List.wrap(extra_signature(state, {module, name, arity}, arguments))

    signatures = extra ++ own

    Enum.reduce(signatures, state, fn {types, _, bounds}, state ->
      scope = Form.scope(:new, module, bounds)
      {fits, _, state} = premise(state, wanted(state, function, types, scope), arguments)
      State.fact(state, Term.any([Term.negate(fits), Term.negate(raises)]))
    end)
  end

  # The function that is being asked about is never taken to return: that would be going round in a circle. When a function
  # is passed on, it has to be one that returns as well.
  defp returning(state, function, arguments, raises) do
    if state.settings.trust_ends and function != List.last(state.stack)[:function] and
         function not in state.settings.distrusted_ends and
         given?(state, function, arguments) do
      state = %{state | ends: MapSet.put(state.ends, function)}
      {side, module, _, _} = function

      state.program
      |> Program.signatures(function)
      |> Enum.reduce(state, fn {types, _, bounds}, state ->
        {fits, state} = arguments_fit(state, types, arguments, Form.scope(side, module, bounds))
        {allowed, state} = allowed(state, function, arguments)

        State.fact(
          state,
          Term.any([Term.negate(fits), Term.negate(allowed), Term.negate(raises)])
        )
      end)
    else
      state
    end
  end

  # What a function ensures. The expression may call other functions, and what those ensure is not looked at.
  defp ensured(state, function, arguments, value, raises) do
    conditions =
      if keeps_ensures?(state, function) and
           not (state.stack |> Enum.drop(-1) |> Enum.any?(&contract?/1)),
         do: Contract.of(state.program, function, :ensures),
         else: []

    if conditions == [] do
      state
    else
      ensured = [function | List.delete(state.equations.ensured, function)]
      state = put_in(state.equations.ensured, ensured)
      {allowed, state} = allowed(state, function, arguments)

      {fits, state} =
        state.program
        |> Program.signatures(function)
        |> Enum.map_reduce(state, fn {types, _, bounds}, state ->
          scope = Form.scope(elem(function, 0), elem(function, 1), bounds)
          arguments_fit(state, types, arguments, scope)
        end)

      signatures = Program.signatures(state.program, function)
      arguments = Enum.concat(arguments, [shaped(state, function, signatures, value)])
      functions = Enum.map(conditions, & &1.function)
      # It promises something only when all of this is so.
      due = Term.all([allowed, Term.any(fits), Term.negate(raises)])
      {holds, state} = all_true(state, functions, arguments, {:call, mfa(function)}, due)
      State.fact(state, Term.any([Term.negate(due), holds]))
    end
  end

  defp keeps_ensures?(%{settings: %{trust_ensures: false}}, _), do: false

  defp keeps_ensures?(%{settings: %{trust_ensures: true} = settings}, function),
    do: function not in settings.distrusted_ensures

  defp keeps_ensures?(%{settings: %{trust_ensures: known}}, function) do
    Reads.note({:ensured, function})
    function in known
  end

  # The last on the stack is the claim that is being asked about.
  defp contract?(frame), do: frame.function |> elem(2) |> Contract.kept?()
  defp mfa({_, module, name, arity}), do: {module, name, arity}

  defp given?(state, function, arguments) do
    state.program
    |> Program.signatures(function)
    |> Enum.all?(fn {types, _, bounds} ->
      types
      |> Enum.zip(arguments)
      |> Enum.all?(fn {type, argument} ->
        match?(%{known: {:function, {:given, _, _}}}, argument) or
          not (Calls.mentions_function?(type) or Calls.mentions_function?(Map.values(bounds)))
      end)
    end)
  end

  # With one signature, it says what comes out. With several, it depends.
  defp spec_facts(state, function, signatures, arguments, {value, raises}) do
    {sure?, state} = said(state, function, signatures, arguments, [{value, raises}])
    {if(sure?, do: shaped(state, function, signatures, value), else: value), state}
  end

  # Each result comes with the condition that it is none. Is it certain that the only signature applies?
  defp said(state, {side, module, _, _} = function, signatures, arguments, results) do
    {allowed, state} = allowed(state, function, arguments)

    {sure, state} =
      Enum.map_reduce(signatures, state, fn {types, result, bounds}, state ->
        scope = Form.scope(side, module, bounds)
        {fits, sure?, state} = premise(state, wanted(state, function, types, scope), arguments)
        {fits, state} = exceptions(state, function, {types, scope}, arguments, fits)

        state =
          Enum.reduce(results, state, fn {value, unless}, state ->
            {returns, state} = Types.assume(state, {result, scope}, value)

            State.fact(
              state,
              Term.any([unless, Term.negate(allowed), Term.negate(fits), returns])
            )
          end)

        {sure? and State.known?(state, allowed), state}
      end)

    {sure == [true], state}
  end

  # Where the `@spec` of a library function is wrong, and where it is right for more than it says. A function of `Enum` that goes
  # through a whole list raises at the end of an improper one. So for its result it is enough to know that there is a list.
  defp exceptions(state, {_, module, name, arity}, {types, scope}, arguments, fits) do
    cond do
      Program.own?(state.program, module) ->
        {fits, state}

      Library.whole_lists?({module, name, arity}) ->
        {conditions, state} =
          types
          |> Enum.zip(arguments)
          |> Enum.map_reduce(state, fn {type, value}, state ->
            type = Form.by_arity(state.program, {type, scope})
            {condition, _, state} = Types.goal(state, type, value)

            if Form.enumerable?(state.program, type),
              do: {Term.any([condition, Value.is(:C, value), Value.is(:N, value)]), state},
              else: {condition, state}
          end)

        {Term.all(conditions), state}

      wrong = Library.except({module, name, arity}) ->
        {position, literal} = wrong
        {literal, state} = State.literal(state, literal)
        same = Value.same(Enum.at(arguments, position), literal)
        {Term.all([fits, Term.negate(same)]), state}

      true ->
        {fits, state}
    end
  end

  @doc """
  The result of a function, with what its `@spec` says about the parts of it that nothing is known about. The `@spec` is then
  one of those that the answer leans on.
  """
  @spec with_spec(State.t(), Program.function_id(), [Value.t()], Value.t()) :: Eval.result()
  def with_spec(state, function, arguments, value) do
    signatures = Program.signatures(state.program, function)
    better = shaped(state, function, signatures, value)

    if better != value and state.settings.trust_specs and
         function not in state.settings.distrusted_specs do
      {allowed, state} = allowed(state, function, arguments)
      [{types, _, bounds}] = signatures
      {side, module, _, _} = function
      scope = Form.scope(side, module, bounds)

      {_, sure?, state} =
        applies(state, wanted(state, function, types, scope), arguments, &Types.require/3)

      if sure? and State.known?(state, allowed),
        do: {better, %{state | trusted: MapSet.put(state.trusted, function)}},
        else: {value, state}
    else
      {value, state}
    end
  end

  # The value, with what the `@spec` says about its shape. For this it has to be known that the `@spec` applies.
  defp shaped(state, function, signatures, %Value{known: {:either, condition, yes, no}} = value) do
    [yes, no] = for part <- [yes, no], do: shaped(state, function, signatures, part)
    %{value | known: {:either, condition, yes, no}}
  end

  defp shaped(state, {side, module, _, _}, [{_, result, bounds}], %Value{known: nil} = value) do
    scope = Form.scope(side, module, bounds)

    case Types.typed(state.program, {result, scope}, value.term) do
      %{known: {kind, _} = known} when kind in [:list_of, :map_of] -> %{value | known: known}
      _ -> value
    end
  end

  defp shaped(_, _, _, value), do: value

  # What the arguments of a call have to be, so that the `@spec` says something about it. The authors of a library say that a
  # function returns a boolean, and mean that it should. For the code of the project the `@spec` is what was checked.
  defp wanted(state, {_, module, _, _}, types, scope) do
    types = Enum.map(types, &{&1, scope})

    if Program.own?(state.program, module),
      do: types,
      else: Enum.map(types, &Form.by_arity(state.program, &1))
  end

  @doc "The condition that arguments fit their declared types. It can be false for some that do."
  @spec arguments_fit(State.t(), [Form.type()], [Value.t()], Form.scope()) ::
          {Term.t(), State.t()}
  def arguments_fit(state, types, arguments, scope),
    do: fits(state, Enum.map(types, &{&1, scope}), arguments)

  @doc "The condition that values have these types. It can be false for some that do."
  @spec fits(State.t(), [Form.typed()], [Value.t()]) :: {Term.t(), State.t()}
  def fits(state, types, values) do
    {fits, _, state} = applies(state, types, values, &Types.require/3)
    {fits, state}
  end

  # The same as something that a fact only follows from: "if the arguments fit, then". If they do not, then a list among them has
  # an element that is wrong, and that one can be named. See `Sequent.Types.goal/3`.
  defp premise(state, types, values), do: applies(state, types, values, &Types.goal/3)

  # The same condition, and whether it is known to hold.
  defp applies(state, types, values, condition) do
    {conditions, state} =
      types
      |> Enum.zip(values)
      |> Enum.map_reduce(state, fn {type, value}, state ->
        {condition, _, state} = condition.(state, type, value)
        {{condition, Types.sure?(state, type, value) or State.known?(state, condition)}, state}
      end)

    {conditions, sure} = Enum.unzip(conditions)
    {Term.all(conditions), Enum.all?(sure), state}
  end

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
