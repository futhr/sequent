defmodule Sequent.Eval do
  @moduledoc """
  Reads Elixir's compiled form step by step, as the VM would run it, but for all inputs at once.

  Reading an expression gives a value and a new state. The state holds what the program did on the way:
  what may have raised, and what was asked of the outside world. See `Sequent.State`.

  Nothing is refused. A construct that is not understood may return anything or not return, and is named in
  the answer. The evaluator never talks to the engine.
  """

  alias Sequent.Calls
  alias Sequent.Eval.Bits
  alias Sequent.Eval.Call
  alias Sequent.Eval.Handed
  alias Sequent.Eval.Pattern
  alias Sequent.Eval.Try
  alias Sequent.Identity
  alias Sequent.Primitives.Patterns
  alias Sequent.Purity
  alias Sequent.Reader
  alias Sequent.State
  alias Sequent.Term
  alias Sequent.Value

  @type result :: {Value.t(), State.t()}

  @doc "Reads an expression. After something that always raises, nothing more is read."
  @spec expr(State.t(), Macro.t()) :: result()
  def expr(%State{raised: true} = state, _), do: {State.nothing(), state}
  def expr(state, code), do: state |> State.step() |> read(code)

  @doc "Reads several expressions from left to right."
  @spec exprs(State.t(), [Macro.t()]) :: {[Value.t()], State.t()}
  def exprs(state, codes) do
    Enum.map_reduce(codes, state, fn code, state ->
      {value, state} = expr(state, code)
      State.name_value(state, value)
    end)
  end

  @doc """
  Finds the first clause that fits the values and reads its body.

  Clauses have the shape of `t:Sequent.Reader.clause/0`. When none fits, `otherwise` is called.
  """
  @spec clauses(State.t(), [Reader.clause()], [Value.t()], (State.t() -> result())) :: result()
  def clauses(state, [], _, otherwise), do: otherwise.(state)

  def clauses(state, [{meta, patterns, guards, body} | rest], values, otherwise) do
    {condition, variables, state} = state |> State.at(meta) |> Pattern.match_all(patterns, values)
    {guard, state} = guards(state, guards, variables, condition)

    State.branch(
      state,
      Term.all([condition, guard]),
      &expr(State.bind(&1, variables), body),
      &clauses(&1, rest, values, otherwise)
    )
  end

  @doc "Turns `patterns -> body` clauses into the shape that `clauses/4` takes."
  @spec arrows([Macro.t()]) :: [Reader.clause()]
  def arrows(clauses) do
    for {:->, meta, [head, body]} <- clauses do
      case head do
        [{:when, _, parts}] -> {meta, Enum.drop(parts, -1), [List.last(parts)], body}
        patterns -> {meta, patterns, [], body}
      end
    end
  end

  # A guard is not asked for when the patterns already do not fit.
  defp guards(state, [], _, _), do: {true, state}
  defp guards(state, _, _, false), do: {false, state}

  defp guards(state, guards, variables, _) do
    {conditions, state} = Enum.map_reduce(guards, state, &guard(&2, &1, variables))
    {Term.any(conditions), state}
  end

  # A guard that raises counts as false, and `when a when b` tries `b` even if `a` raised.
  defp guard(state, {:when, _, [left, right]}, variables) do
    {left, state} = guard(state, left, variables)
    {right, state} = guard(state, right, variables)
    {Term.any([left, right]), state}
  end

  defp guard(state, guard, variables) do
    {value, inner} = expr(State.bind(%{state | raised: false}, variables), guard)
    {yes, inner} = State.literal(inner, true)
    holds = if inner.raised == true, do: false, else: Value.same(value, yes)

    after_guard = %{
      inner
      | raised: state.raised,
        sites: state.sites,
        history: state.history,
        env: state.env
    }

    {Term.all([Term.negate(inner.raised), holds]), after_guard}
  end

  # -- Blocks and decisions ----------------------------------------------------------------------

  defp read(state, {:__block__, _, []}), do: State.literal(state, nil)

  defp read(state, {:__block__, _, codes}) do
    Enum.reduce(codes, {State.nothing(), state}, fn code, {_, state} -> expr(state, code) end)
  end

  defp read(state, {:=, meta, [pattern, code]}) do
    {[value], state} = exprs(state, [code])
    {condition, variables, state} = Pattern.match_all(state, [pattern], [value])
    state = state |> State.at(meta) |> State.raise_if(Term.negate(condition), :no_match)
    {value, State.bind(state, variables)}
  end

  defp read(state, {:case, meta, [subject, [do: clauses]]}) do
    {[value] = values, state} = exprs(state, [subject])

    State.scoped(state, fn state ->
      state = state |> State.at(meta) |> State.look(:case, value)
      clauses(state, arrows(clauses), values, &never(State.at(&1, meta), {:no_clause, :case}))
    end)
  end

  defp read(state, {:cond, meta, [[do: clauses]]}) do
    State.scoped(state, &cond_clauses(&1, clauses, meta))
  end

  defp read(state, {:with, _, parts}) when is_list(parts) do
    {options, steps} = List.pop_at(parts, -1)
    State.scoped(state, &with_steps(&1, steps, options))
  end

  defp read(state, {{:., _, [:erlang, operator]}, meta, [left, right]})
       when operator in [:andalso, :orelse] do
    {[left], state} = exprs(state, [left])
    {yes, state} = State.literal(state, true)
    {no, state} = State.literal(state, false)
    {is_true, is_false} = {Value.same(left, yes), Value.same(left, no)}

    state =
      state
      |> State.at(meta)
      |> State.raise_if(Term.negate(Term.any([is_true, is_false])), :not_a_boolean)

    case operator do
      :andalso -> State.branch(state, is_true, &expr(&1, right), &{no, &1})
      :orelse -> State.branch(state, is_false, &expr(&1, right), &{yes, &1})
    end
  end

  # -- Building values ---------------------------------------------------------------------------

  defp read(state, {:{}, _, [:re_pattern, a, b, c, bytes] = codes})
       when is_integer(a) and is_integer(b) and is_integer(c) and is_binary(bytes),
       do: Patterns.in_code(state, List.to_tuple(codes)) || tuple(state, codes)

  defp read(state, {:{}, _, codes}), do: tuple(state, codes)
  defp read(state, {left, right}), do: tuple(state, [left, right])
  defp read(state, [_ | _] = codes), do: list(state, codes)

  defp read(state, {:%{}, meta, [{:|, _, [map, pairs]}]}) do
    {[map], state} = exprs(state, [map])
    update(state, meta, map, pairs)
  end

  defp read(state, {:%{}, _, pairs}) do
    {pairs, state} = pairs(state, pairs)
    State.map(state, pairs)
  end

  # Elixir 1.18 fails here when the value is another struct. Later versions do not look.
  defp read(state, {:%, meta, [struct, {:%{}, _, [{:|, _, [map, pairs]}]}]})
       when is_atom(struct) do
    {[map], state} = exprs(state, [map])
    {is_struct, state} = struct?(state, map, struct)
    {checked, state} = State.apply_unknown(state, {:struct_is_checked, struct}, :Bool, [map.term])
    wrong = Term.all([Term.negate(is_struct), checked])

    state
    |> State.at(meta)
    |> State.raise_if(wrong, {:not_a_struct, struct})
    |> update(meta, map, pairs)
  end

  defp read(state, {:%, meta, [struct, {:%{}, _, pairs}]}) when is_atom(struct) do
    {defaults, state} = state |> State.at(meta) |> defaults(struct)
    {pairs, state} = pairs(state, pairs)
    State.put(state, defaults, pairs)
  end

  defp read(state, {:<<>>, meta, segments}), do: Bits.build(state, meta, segments)

  # -- Functions ---------------------------------------------------------------------------------

  defp read(state, {:fn, meta, clauses} = code) do
    # A function that `open_comprehension/4` made has no number. Its text has to be looked for each time.
    {text, taken, state} = text(state, code, meta[:sequent] && {:fn, meta[:sequent]})
    {:->, _, [head, _]} = hd(clauses)

    arity =
      case head do
        [{:when, _, parts}] -> length(parts) - 1
        patterns -> length(patterns)
      end

    place = {state.module, state.function, meta[:sequent]}
    {name, arity_outside} = state.function
    written_in = {state.side, state.module, name, arity_outside}
    function = {:fn, clauses, state.env, written_in}
    State.function(state, text, place, taken, function, arity)
  end

  defp read(state, {:&, _, [{:/, _, [{{:., _, [module, name]}, _, _}, arity]}]})
       when is_atom(module) and is_integer(arity) do
    place = {:named, module, name, arity}

    if Sequent.Program.absent?(state.program, {state.side, module, name, arity}) do
      absent = {:absent, {module, name, arity}}
      State.function(state, absent, place, [], absent, arity)
    else
      capture(state, module, name, arity, place)
    end
  end

  defp read(state, {:&, meta, [{:/, _, [{name, _, context}, arity]}]})
       when is_atom(name) and is_atom(context) and is_integer(arity) do
    capture(state, state.module, name, arity, {state.module, state.function, meta[:sequent]})
  end

  # -- Calls -------------------------------------------------------------------------------------

  # `value.name` reads a field. With a module in `value` it is a call.
  defp read(state, {{:., _, [subject, name]}, meta, []})
       when is_atom(name) and not is_atom(subject) do
    {[value], state} = exprs(state, [subject])
    state = State.at(state, meta)

    if meta[:no_parens],
      do: field_or_call(state, value, name),
      else: Call.on_module(state, value, name, [])
  end

  defp read(state, {{:., _, [module, name]}, meta, arguments})
       when is_atom(name) and is_list(arguments) do
    if is_atom(module) do
      {arguments, state} = exprs(state, arguments)
      Call.remote(State.at(state, meta), {state.side, module, name, length(arguments)}, arguments)
    else
      {[module | arguments], state} = exprs(state, [module | arguments])
      Call.on_module(State.at(state, meta), module, name, arguments)
    end
  end

  defp read(state, {{:., _, [function]}, meta, arguments}) when is_list(arguments) do
    {[function | arguments], state} = exprs(state, [function | arguments])
    Call.value(State.at(state, meta), function, arguments)
  end

  # The compiler makes small functions for default arguments and overridden functions.
  defp read(state, {:super, meta, arguments} = code) when is_list(arguments) do
    case meta[:super] do
      {_, name} -> local(state, name, meta, arguments)
      _ -> not_understood(state, :super, code)
    end
  end

  # -- What is not looked into, or only partly ----------------------------------------------------

  defp read(state, {:try, meta, [options]} = code),
    do: state |> State.at(meta) |> Try.read(options, code)

  defp read(state, {:receive, meta, [_ | _]} = code),
    do: state |> State.at(meta) |> not_understood(:receive, code)

  defp read(state, {:for, meta, parts} = code) when is_list(parts) do
    {options, steps} = List.pop_at(parts, -1)
    state = State.at(state, meta)
    kind = collects(options)

    # Reading the loop step by step needs all its lists. Otherwise the state from before is used again.
    case kind in [:list, :map] && comprehension(state, steps, options[:do]) do
      {elements, inner} ->
        {result, inner} = collect(inner, kind, Enum.reverse(elements))
        {result, %{inner | env: state.env}}

      _ ->
        open_comprehension(state, kind, steps, code)
    end
  end

  # -- Names and literals ------------------------------------------------------------------------

  defp read(state, {:__STACKTRACE__, _, context}) when is_atom(context) do
    {list, state} = State.fresh(state, :V)
    {Value.new(list, :stacktrace), state}
  end

  defp read(state, {name, meta, context} = variable) when is_atom(name) and is_atom(context) do
    case State.variable(state, variable) do
      {:ok, value} -> {value, state}
      :error -> state |> State.at(meta) |> not_understood({:variable, name}, nil)
    end
  end

  defp read(state, {name, meta, arguments} = code) when is_atom(name) and is_list(arguments) do
    if Sequent.Program.defined?(
         state.program,
         {state.side, state.module, name, length(arguments)}
       ),
       do: local(state, name, meta, arguments),
       else: state |> State.at(meta) |> not_understood({:form, name}, code)
  end

  defp read(state, literal), do: State.literal(state, literal)

  # -- Decisions ---------------------------------------------------------------------------------

  defp never(state, reason), do: {State.nothing(), State.raise_if(state, true, reason)}

  defp cond_clauses(state, [], meta), do: never(State.at(state, meta), {:no_clause, :cond})

  defp cond_clauses(state, [{:->, _, [[test], body]} | rest], meta) do
    {value, state} = expr(state, test)
    State.branch(state, Value.truthy(value), &expr(&1, body), &cond_clauses(&1, rest, meta))
  end

  defp with_steps(state, [], options), do: expr(state, options[:do])

  defp with_steps(state, [{:<-, meta, [pattern, code]} | rest], options) do
    {[value], state} = exprs(state, [code])

    {pattern, guards} =
      case pattern do
        {:when, _, [pattern, guard]} -> {pattern, [guard]}
        pattern -> {pattern, []}
      end

    {condition, variables, state} = Pattern.match_all(state, [pattern], [value])
    {guard, state} = guards(state, guards, variables, condition)

    State.branch(
      state,
      Term.all([condition, guard]),
      &with_steps(State.bind(&1, variables), rest, options),
      fn state ->
        case options[:else] do
          nil ->
            {value, state}

          clauses ->
            state
            |> State.at(meta)
            |> State.look(:with, value)
            |> clauses(
              arrows(clauses),
              [value],
              &never(State.at(&1, meta), {:no_clause, :with})
            )
        end
      end
    )
  end

  defp with_steps(state, [code | rest], options) do
    {_, state} = expr(state, code)
    with_steps(state, rest, options)
  end

  # -- Values with parts -------------------------------------------------------------------------

  defp tuple(state, codes) do
    {values, state} = exprs(state, codes)
    State.tuple(state, values)
  end

  defp list(state, codes) do
    {last, first} = List.pop_at(codes, -1)

    {last, tail} =
      case last do
        {:|, _, [last, tail]} -> {last, tail}
        last -> {last, []}
      end

    {elements, state} = exprs(state, first)
    {[last, tail], state} = exprs(state, [last, tail])
    State.list(state, Enum.concat(elements, [last]), tail)
  end

  defp pairs(state, pairs) do
    {values, state} = exprs(state, Enum.flat_map(pairs, &Tuple.to_list/1))
    {values |> Enum.chunk_every(2) |> Enum.map(&List.to_tuple/1), state}
  end

  # The VM reads the new values before it looks at the map.
  defp update(state, meta, map, pairs) do
    {pairs, state} = pairs(state, pairs)
    state = state |> State.at(meta) |> State.note_map(map)
    state = State.raise_if(state, Term.negate(Value.is(:M, map)), :not_a_map)

    state =
      Enum.reduce(pairs, state, fn {key, _}, state ->
        {present, _, state} = State.lookup(state, map, key)
        State.raise_if(state, Term.negate(present), {:no_key, key_name(key)})
      end)

    State.put(state, map, pairs)
  end

  defp key_name(key) do
    case Value.literal(key) do
      {:ok, name} -> {:known, name}
      :error -> :unknown
    end
  end

  defp struct?(state, value, struct) do
    {name, state} = State.literal(state, :__struct__)
    {struct, state} = State.literal(state, struct)
    {present, found, state} = State.lookup(state, value, name)
    {Term.all([Value.is(:M, value), present, Value.same(found, struct)]), state}
  end

  defp defaults(state, struct) do
    function = {state.side, struct, :__struct__, 0}

    if Sequent.Program.defined?(state.program, function) do
      Call.read(state, function, [])
    else
      {name, state} = State.literal(state, :__struct__)
      {struct_name, state} = State.literal(state, struct)
      {fields, state} = State.apply_unknown(state, {:struct_fields, struct}, :Int, [])
      state = State.note_unknown(state, {:struct, struct})
      State.put(state, Value.new({:M, [fields]}), [{name, struct_name}])
    end
  end

  # -- Functions and fields ----------------------------------------------------------------------

  defp local(state, name, meta, arguments) do
    {arguments, state} = exprs(state, arguments)

    Call.named(
      State.at(state, meta),
      {state.side, state.module, name, length(arguments)},
      arguments
    )
  end

  defp capture(state, module, name, arity, place) do
    side = Sequent.Program.side_of(state.program, state.side, module)
    function = {side, module, name, arity}
    {key, state} = Call.key(state, function)
    State.function(state, {:capture, key}, place, [], {:capture, function}, arity)
  end

  defp field_or_call(state, value, name) do
    {key, state} = State.literal(state, name)
    state = State.note_map(state, value)

    field = fn state ->
      {present, field, state} = State.lookup(state, value, key)
      {field, State.raise_if(state, Term.negate(present), {:no_key, {:known, name}})}
    end

    # In a clause for a struct it is no module, and there is nothing to say about a call.
    if State.known_here?(state, Value.is(:M, value)),
      do: field.(state),
      else: State.branch(state, Value.is(:M, value), field, &Call.on_module(&1, value, name, []))
  end

  @doc """
  The text of a piece of code, and the values that it takes from outside.

  The place decides which text and which variables these are, so they are looked for once. Without a place they are
  looked for each time.
  """
  @spec text(State.t(), Macro.t(), term()) :: {term(), [Value.t()], State.t()}
  def text(state, code, place) do
    %{program: program, side: side, module: module, env: env} = state
    key = {:closure, side, module, state.function, place}

    {text, calls, outer} =
      if place == nil,
        do: Identity.read(program, side, module, code, &is_map_key(env, &1)),
        else:
          Sequent.Program.remember(program, key, fn ->
            Identity.read(program, side, module, code, &is_map_key(env, &1))
          end)

    {keys, state} = Enum.map_reduce(calls, state, &Call.key(&2, &1))
    {{text, keys}, Enum.map(outer, &Map.fetch!(env, &1)), state}
  end

  # -- Code that is not looked into ----------------------------------------------------------------

  # One step whose result depends on the text and on the values that it takes from outside.
  defp not_understood(state, what, code) do
    {text, taken, state} = text(state, code, nil)
    state = state |> Handed.inside(code, taken) |> State.note_unknown(what)
    key = {:code, what, text}

    if Purity.pure_code?(state.program, state.side, state.module, code) and code != nil do
      {value, raises, state} = State.answer(state, key, taken)
      {value, State.raise_if(state, raises, {:unknown, what})}
    else
      {value, raises, state} = State.effect(state, key, taken)
      {value, State.raise_if(state, raises, {:unknown, what})}
    end
  end

  # What a comprehension makes, if it is a plain one.
  defp collects(options) do
    case Enum.sort(Keyword.delete(options, :do)) do
      [] -> :list
      [into: []] -> :list
      [into: {:%{}, _, []}] -> :map
      [reduce: start] -> {:reduce, start}
      _ -> nil
    end
  end

  defp collect(state, :list, elements), do: State.list(state, elements)

  defp collect(state, :map, elements) do
    pairs = Enum.map(elements, &Pattern.pair/1)
    fits = Term.all(Enum.map(pairs, &elem(&1, 0)))

    state
    |> State.raise_if(Term.negate(fits), {:raises, {Map, :new, 1}})
    |> State.map(Enum.map(pairs, &elem(&1, 1)))
  end

  # Over a list that is not known to its end, a comprehension is the same as `Enum.map/2` and `Enum.flat_map/2`. A
  # comprehension that makes a map stops at the first element that is no pair, so there the body must have no effects.
  defp open_comprehension(state, kind, steps, {:for, _, parts} = code) do
    body = List.last(parts)[:do]
    pure? = fn -> Purity.pure_code?(state.program, state.side, state.module, body) end

    cond do
      kind == nil or Enum.any?(steps, &match?({:<<>>, _, _}, &1)) ->
        not_understood(state, :for, code)

      kind == :list ->
        expr(state, as_calls(steps, body))

      match?({:reduce, _}, kind) ->
        expr(state, as_steps(steps, elem(kind, 1), body))

      pure?.() ->
        {list, state} = expr(state, as_calls(steps, body))
        Call.named(state, {state.side, :maps, :from_list, 1}, [list])

      true ->
        not_understood(state, :for, code)
    end
  end

  defp as_calls([{:<-, _, [{name, _, context} = variable, list]}], body)
       when is_atom(name) and is_atom(context),
       do: on_each(:map, list, [{:->, [], [[variable], body]}])

  defp as_calls([{:<-, _, [pattern, list]} | rest], body) do
    other = {:->, [], [[{:_, [], nil}], []]}
    on_each(:flat_map, list, [{:->, [], [[pattern], as_calls(rest, body)]}, other])
  end

  defp as_calls([filter | rest], body) do
    stop =
      {:->, [], [[{:when, [], [{:sequent_kept, [], nil}, falsy({:sequent_kept, [], nil})]}], []]}

    {:case, [], [filter, [do: [stop, {:->, [], [[{:_, [], nil}], as_calls(rest, body)]}]]]}
  end

  defp as_calls([], body), do: [body]

  # With `:reduce`, each generator is a call of `Enum.reduce/3` that starts with what there is so far. An element that does not
  # fit, or that a filter leaves out, changes nothing.
  @so_far {:sequent_so_far, [], nil}
  defp as_steps([{:<-, _, [pattern, list]} | rest], start, clauses) do
    step = {:->, [], [with_so_far(pattern), as_steps(rest, @so_far, clauses)]}
    other = {:->, [], [[{:_, [], nil}, @so_far], @so_far]}

    steps =
      if match?({name, _, context} when is_atom(name) and is_atom(context), pattern),
        do: [step],
        else: [step, other]

    {{:., [], [Enum, :reduce]}, [], [list, start, {:fn, [], steps}]}
  end

  defp as_steps([filter | rest], start, clauses) do
    left_out = [{:when, [], [{:sequent_kept, [], nil}, falsy({:sequent_kept, [], nil})]}]
    kept = {:->, [], [[{:_, [], nil}], as_steps(rest, start, clauses)]}
    {:case, [], [filter, [do: [{:->, [], [left_out, start]}, kept]]]}
  end

  defp as_steps([], start, clauses), do: {:case, [], [start, [do: clauses]]}

  defp with_so_far({:when, meta, [pattern, guard]}),
    do: [{:when, meta, [pattern, @so_far, guard]}]

  defp with_so_far(pattern), do: [pattern, @so_far]

  defp falsy(value) do
    is = fn literal -> {{:., [], [:erlang, :"=:="]}, [], [value, literal]} end
    {{:., [], [:erlang, :orelse]}, [], [is.(nil), is.(false)]}
  end

  defp on_each(name, list, clauses), do: {{:., [], [Enum, name]}, [], [list, {:fn, [], clauses}]}

  # The elements in reverse order, or `nil` when a list is not known to its end.
  defp comprehension(state, steps, body), do: comprehension(state, steps, body, [])

  defp comprehension(state, [], body, done) do
    {[value], state} = exprs(state, [body])
    {[value | done], state}
  end

  defp comprehension(state, [{:<-, _, [pattern, code]} | rest], body, done) do
    {pattern, guards} =
      case pattern do
        {:when, _, [pattern, guard]} -> {pattern, [guard]}
        pattern -> {pattern, []}
      end

    {[list], state} = exprs(state, [code])
    elements = Value.elements(list)

    if elements do
      Enum.reduce_while(elements, {done, state}, fn element, {done, state} ->
        {condition, variables, state} = Pattern.match_all(state, [pattern], [element])
        {guard, state} = guards(state, guards, variables, condition)

        case Term.all([condition, guard]) do
          true -> state |> State.bind(variables) |> comprehension(rest, body, done) |> continue()
          false -> {:cont, {done, state}}
          _ -> {:halt, nil}
        end
      end)
    end
  end

  defp comprehension(_, [{:<<>>, _, _} | _], _, _), do: nil

  defp comprehension(state, [filter | rest], body, done) do
    {value, state} = expr(state, filter)

    case Value.truthy(value) do
      true -> comprehension(state, rest, body, done)
      false -> {done, state}
      _ -> nil
    end
  end

  defp continue(nil), do: {:halt, nil}
  defp continue(result), do: {:cont, result}

  @doc "Is everything that this function value can do pure?"
  @spec pure_function?(State.t(), Value.t()) :: boolean()
  def pure_function?(state, %Value{known: {:function, function}}) do
    case function do
      {:fn, clauses, _, {side, module, _, _}} ->
        state.program
        |> Calls.in_code(side, module, clauses)
        |> Enum.all?(&Purity.pure_call?(state.program, side, &1))

      {:capture, function} ->
        Purity.taken_as_pure?(state.program, function)

      {:given, _, _} ->
        true

      {:absent, _} ->
        true
    end
  end

  def pure_function?(state, %Value{known: {:either, _, yes, no}}) do
    pure_function?(state, yes) and pure_function?(state, no)
  end

  def pure_function?(_, _), do: false
end
