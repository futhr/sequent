defmodule Sequent.Primitives.Lists do
  @moduledoc """
  Models of `:lists` and `Enum`. See `Sequent.Primitives`.

  A loop over a list whose elements are all known is simply followed, in the order and as often as the real
  function calls its argument. For other lists only a few functions say something: membership, search and
  length.
  """

  alias Sequent.Eval
  alias Sequent.Eval.Call
  alias Sequent.Eval.Pattern
  alias Sequent.Primitives
  alias Sequent.Primitives.Maps
  alias Sequent.Primitives.Ranges
  alias Sequent.State
  alias Sequent.Term
  alias Sequent.Types
  alias Sequent.Value

  # How many elements of an open list are looked at when membership is asked for.
  @looked_at 8

  # The largest position in a tuple that every VM takes. It has to be a small integer, and with 32 bits this is the largest one.
  @last_position 134_217_727

  @doc "What the function gives for these arguments, or `nil` when there is no model."
  @spec call(State.t(), mfa(), [Value.t()]) :: Eval.result() | nil
  def call(state, {:lists, name, arity}, arguments), do: erlang(state, name, arity, arguments)

  def call(state, {Enum, name, 2}, arguments) when name in [:member?, :__in__] do
    [list, value] = if name == :member?, do: arguments, else: Enum.reverse(arguments)

    Ranges.ask(state, {name, 2}, arguments, list) ||
      State.branch(
        state,
        Primitives.list?(list),
        &member(&1, value, list),
        &Call.unknown(&1, {state.side, Enum, :member?, 2}, [list, value])
      )
  end

  def call(state, {Enum, :count, 1}, [collection] = arguments) do
    Ranges.ask(state, {:count, 1}, arguments, collection) || walk(state, :count, collection, [])
  end

  def call(state, {Enum, name, _}, [collection | rest]), do: walk(state, name, collection, rest)
  def call(_, _, _), do: nil

  defp walk(state, name, collection, rest) do
    case Value.elements(collection) || pairs(state, collection) do
      nil -> open(state, name, collection, rest)
      {elements, state} -> loop(state, name, elements, rest)
      elements -> state |> handed_on(name, rest) |> loop(name, elements, rest)
    end
  end

  # For a list these leave the work to `:lists`, and so they fail like it. The others look at a function only when they call it.
  defp handed_on(state, name, rest) when name in [:map, :each, :reduce] do
    takes = if name == :reduce, do: 2, else: 1
    needs_function(state, {Enum, name, length(rest) + 1}, List.last(rest), takes)
  end

  defp handed_on(state, _, _), do: state

  # A known map is walked as a list of pairs, if the order is known.
  defp pairs(state, collection) do
    with {pairs, state} <- Maps.pairs(state, collection) do
      {list, state} = Maps.tuples(state, pairs)
      {Value.elements(list), state}
    end
  end

  # -- `:lists`, which takes the list last -------------------------------------------------------

  defp erlang(state, :member, 2, [value, list]) do
    state =
      State.raise_if(
        state,
        Term.negate(Primitives.list?(list)),
        {:bad_argument, {:lists, :member, 2}}
      )

    member(state, value, list)
  end

  defp erlang(state, :keyfind, 3, [key, index, list]), do: keyfind(state, key, index, list)

  defp erlang(state, :keymember, 3, [key, index, list]) do
    {found, state} = keyfind(state, key, index, list)
    {no, state} = State.literal(state, false)
    State.boolean(state, Term.negate(Value.same(found, no)))
  end

  defp erlang(state, :append, 2, [left, right]),
    do: Primitives.call(state, {:erlang, :++, 2}, [left, right])

  defp erlang(state, :reverse, 2, [list, tail]) do
    with elements when elements != nil <- Value.elements(list) do
      State.list(state, Enum.reverse(elements), tail)
    end
  end

  # Erlang wants `true` or `false` from a test. `Enum` takes any value.
  defp erlang(state, name, 2, [function, list]) when name in [:filter, :any, :all] do
    with elements when elements != nil <- Value.elements(list) do
      state = needs_function(state, {:lists, name, 2}, function, 1)

      if name == :filter do
        {tests, state} = Enum.map_reduce(elements, state, &test(&2, name, function, &1))
        keep(state, :filter, Enum.zip(elements, tests))
      else
        first_hit(state, name, function, elements)
      end
    end
  end

  defp erlang(state, name, 2, [function, list]) when name in [:map, :foreach, :flatmap] do
    with elements when elements != nil <- Value.elements(list) do
      same = %{map: :map, foreach: :each, flatmap: :flat_map}

      state
      |> needs_function({:lists, name, 2}, function, 1)
      |> loop(same[name], elements, [function])
    end
  end

  defp erlang(state, name, 1, [list]) when name in [:reverse, :sum] do
    with elements when elements != nil <- Value.elements(list),
         do: loop(state, name, elements, [])
  end

  defp erlang(state, name, 3, [function, start, list]) when name in [:foldl, :foldr] do
    with elements when elements != nil <- Value.elements(list) do
      elements = if name == :foldl, do: elements, else: Enum.reverse(elements)

      state
      |> needs_function({:lists, name, 3}, function, 2)
      |> loop(:reduce, elements, [start, function])
    end
  end

  defp erlang(_, _, _, _), do: nil

  # Erlang looks at the function before the list, so an empty list does not make up for a value that cannot be called. SQ03-R56.
  defp needs_function(state, called, function, takes) do
    {fits, state} = Types.function?(state, function, takes)
    State.raise_if(state, Term.negate(fits), {:no_clause, called})
  end

  defp test(state, name, function, element) do
    {value, state} = Call.value(state, function, [element])
    {value, state} = State.name_value(state, value)
    wrong = Term.negate(Types.boolean?(value))
    {value, State.raise_if(state, wrong, {:raises, {:lists, name, 2}})}
  end

  defp first_hit(state, name, _, []), do: State.literal(state, name == :all)

  defp first_hit(state, name, function, [element | rest]) do
    {value, state} = test(state, name, function, element)
    hit = if name == :any, do: Value.truthy(value), else: Term.negate(Value.truthy(value))

    State.branch(
      state,
      hit,
      &State.literal(&1, name == :any),
      &first_hit(&1, name, function, rest)
    )
  end

  # -- A list whose elements are known -----------------------------------------------------------

  defp loop(state, :map, elements, [function]) do
    {values, state} = call_each(state, function, elements)
    State.list(state, values)
  end

  defp loop(state, :each, elements, [function]) do
    {_, state} = call_each(state, function, elements)
    State.literal(state, :ok)
  end

  defp loop(state, :flat_map, elements, [function]) do
    {values, state} = call_each(state, function, elements)
    lists = Enum.map(values, &Value.elements/1)
    if Enum.all?(lists), do: State.list(state, Enum.concat(lists)), else: nil
  end

  defp loop(state, name, elements, [function]) when name in [:filter, :reject] do
    {tests, state} = call_each(state, function, elements)
    keep(state, name, Enum.zip(elements, tests))
  end

  defp loop(state, :split_with, elements, [function]) do
    {tests, state} = call_each(state, function, elements)
    pairs = Enum.zip(elements, tests)
    {left, state} = keep(state, :filter, pairs)
    {right, state} = keep(state, :reject, pairs)
    State.tuple(state, [left, right])
  end

  defp loop(state, name, elements, [function]) when name in [:any?, :all?, :find, :find_value] do
    {default, state} = State.literal(state, default(name))
    search(state, name, elements, function, default)
  end

  defp loop(state, name, elements, [default, function]) when name in [:find, :find_value] do
    search(state, name, elements, function, default)
  end

  defp loop(state, name, elements, []) when name in [:any?, :all?] do
    tests = Enum.map(elements, &Value.truthy/1)
    State.boolean(state, if(name == :any?, do: Term.any(tests), else: Term.all(tests)))
  end

  defp loop(state, :reduce, elements, [start, function]) do
    Enum.reduce(elements, {start, state}, fn element, {total, state} ->
      {value, state} = Call.value(state, function, [element, total])
      State.name_value(state, value)
    end)
  end

  defp loop(state, :reduce, [first | rest], [function]),
    do: loop(state, :reduce, rest, [first, function])

  defp loop(state, :reduce_while, elements, [start, function]),
    do: reduce_while(state, elements, start, function)

  defp loop(state, :sum, elements, []) do
    {zero, state} = State.literal(state, 0)

    Enum.reduce(elements, {zero, state}, fn element, {total, state} ->
      Primitives.call(state, {:erlang, :+, 2}, [element, total])
    end)
  end

  defp loop(state, :count, elements, []), do: State.literal(state, length(elements))
  defp loop(state, :reverse, elements, []), do: State.list(state, Enum.reverse(elements))
  defp loop(state, :to_list, elements, []), do: State.list(state, elements)
  defp loop(state, :empty?, elements, []), do: State.literal(state, elements == [])

  defp loop(state, :with_index, elements, []) do
    {pairs, state} =
      elements
      |> Enum.with_index()
      |> Enum.map_reduce(state, fn {element, index}, state ->
        {index, state} = State.literal(state, index)
        State.tuple(state, [element, index])
      end)

    State.list(state, pairs)
  end

  defp loop(state, :join, elements, rest), do: join(state, elements, rest)

  defp loop(state, :map_join, elements, rest) do
    {function, separator} = List.pop_at(rest, -1)
    {values, state} = call_each(state, function, elements)
    join(state, values, separator)
  end

  defp loop(_, _, _, _), do: nil

  defp keep(state, name, pairs) do
    {empty, state} = State.literal(state, [])

    List.foldr(pairs, {empty, state}, fn {element, test}, {list, state} ->
      keep = if name == :filter, do: Value.truthy(test), else: Term.negate(Value.truthy(test))
      {longer, state} = State.cons(state, element, list)
      State.choose(state, keep, longer, list)
    end)
  end

  defp default(:any?), do: false
  defp default(:all?), do: true
  defp default(_), do: nil

  defp call_each(state, function, elements) do
    Enum.map_reduce(elements, state, fn element, state ->
      {value, state} = Call.value(state, function, [element])
      State.name_value(state, value)
    end)
  end

  # The search stops at the first hit, so later elements are not tried after it.
  defp search(state, _, [], _, default), do: {default, state}

  defp search(state, name, [element | rest], function, default) do
    {value, state} = Call.value(state, function, [element])
    {value, state} = State.name_value(state, value)
    hit = if name == :all?, do: Term.negate(Value.truthy(value)), else: Value.truthy(value)

    State.branch(
      state,
      hit,
      fn state ->
        case name do
          :any? -> State.literal(state, true)
          :all? -> State.literal(state, false)
          :find -> {element, state}
          :find_value -> {value, state}
        end
      end,
      &search(&1, name, rest, function, default)
    )
  end

  defp reduce_while(state, [], total, _), do: {total, state}

  defp reduce_while(state, [element | rest], total, function) do
    {value, state} = Call.value(state, function, [element, total])
    {value, state} = State.name_value(state, value)
    next = {:next, [version: 0], nil}
    clauses = [{[{:cont, next}], :cont}, {[{:halt, next}], :halt}]

    {[continue, stop], state} =
      Enum.map_reduce(clauses, state, fn {pattern, _}, state ->
        {condition, variables, state} = Pattern.match_all(state, pattern, [value])
        {{condition, variables |> Map.values() |> hd()}, state}
      end)

    State.branch(state, elem(stop, 0), &{elem(stop, 1), &1}, fn state ->
      State.branch(
        state,
        elem(continue, 0),
        &reduce_while(&1, rest, elem(continue, 1), function),
        fn state ->
          {State.nothing(), State.raise_if(state, true, {:raises, {Enum, :reduce_while, 3}})}
        end
      )
    end)
  end

  defp join(state, elements, rest) do
    {separator, state} = if rest == [], do: State.literal(state, ""), else: {hd(rest), state}
    state = State.raise_if(state, Term.negate(Value.is(:B, separator)), :not_a_binary)

    {texts, state} =
      Enum.map_reduce(elements, state, fn element, state ->
        Primitives.call(state, {String.Chars, :to_string, 1}, [element])
      end)

    State.text(state, Enum.intersperse(texts, separator))
  end

  # -- A list that is open -----------------------------------------------------------------------

  # A search gives the default, or an element that passed the test.
  defp open(state, :find, list, [function]) do
    if Eval.pure_function?(state, function) do
      {found, state} = Call.unknown(state, {state.side, Enum, :find, 2}, [list, function])
      {none, state} = State.literal(state, nil)
      {passed, raised, state} = Call.aside(state, function, [found])

      {member, state} =
        case list.known do
          {:list_of, type} -> Types.assume(state, type, found)
          _ -> {true, state}
        end

      hit = Term.all([Term.negate(raised), Value.truthy(passed), member])
      {found, State.fact(state, Term.any([state.raised, Value.same(found, none), hit]))}
    end
  end

  defp open(_, _, _, _), do: nil

  # -- One element -------------------------------------------------------------------------------

  @doc "The condition that the functions of a module, `Enum` or `:lists`, can go through this collection to its end."
  @spec walkable(State.t(), module(), Value.t()) :: {Term.t(), State.t()}
  def walkable(state, :lists, collection) do
    {improper, state} = improper(state, collection)
    {Term.negate(improper), state}
  end

  def walkable(state, Enum, collection) do
    {improper, state} = improper(state, collection)
    {name, state} = State.literal(state, :__struct__)
    {struct?, _, state} = State.lookup(state, collection, name)
    map? = Term.all([Value.is(:M, collection), Term.negate(struct?)])
    {Term.any([Term.negate(improper), map?]), state}
  end

  @doc """
  A value that stands for any one element of a collection, and the condition that it can be an element.

  The condition is not a fact. A list of an impossible type is empty, and has no elements at all.
  """
  @spec some_element(State.t(), Value.t()) :: {Value.t(), Term.t(), State.t()}
  def some_element(state, collection) do
    case collection.known do
      {:list_of, {:form, {:made, :each, source, function}}} ->
        {element, fits, state} = some_element(state, source)
        {value, raised, state} = Call.aside(state, function, [element])
        {value, Term.all([fits, Term.negate(raised)]), state}

      {:list_of, {:form, {:made, :joined, _, _}}} ->
        anything(state)

      {:list_of, {:form, {:made, how, source, test}}} ->
        {element, fits, state} = some_element(state, source)
        {passed, state} = passed(state, how, test, element)
        {element, Term.all([fits, passed]), state}

      {:list_of, type} ->
        Types.some(state, type)

      _ ->
        case Types.pair(state.program, collection) do
          nil ->
            anything(state)

          {key, type} ->
            some_element(state, %{collection | known: {:list_of, {:form, {:tuple, [key, type]}}}})
        end
    end
  end

  defp anything(state) do
    {symbol, state} = State.fresh(state, :V)
    {Value.new(symbol), true, state}
  end

  # What a filter has let through, or what it has left out.
  defp passed(state, how, test, element) do
    {passed, raised, state} = Call.aside(state, test, [element])
    true? = Value.truthy(passed)

    {Term.all([Term.negate(raised), if(how == :kept, do: true?, else: Term.negate(true?))]),
     state}
  end

  @doc """
  What is known about a value if it is an element of this collection. This says less than that it is one.
  """
  @spec element(State.t(), Value.t(), Value.t()) :: {Term.t(), State.t()}
  def element(state, %Value{known: {:list_of, type}}, value), do: Types.assume(state, type, value)
  def element(state, %Value{known: {:literal, []}}, _), do: {false, state}

  def element(state, %Value{known: {:cons, head, tail}}, value) do
    {later, state} = element(state, tail, value)
    {Term.any([Value.same(value, head), later]), state}
  end

  def element(state, _, _), do: {true, state}

  @doc "The same for a list that a function has made from another collection, see `Sequent.Types.Form`."
  @spec made_element(State.t(), {:made, atom(), Value.t(), Value.t()}, Value.t()) ::
          {Term.t(), State.t()}
  def made_element(state, {:made, :each, source, function}, value) do
    {element, fits, state} = some_element(state, source)
    {made, raised, state} = Call.aside(state, function, [element])
    {Term.all([fits, Term.negate(raised), Value.same(value, made)]), state}
  end

  def made_element(state, {:made, :joined, _, _}, _), do: {true, state}

  def made_element(state, {:made, how, source, test}, value) do
    {element, state} = element(state, source, value)
    {passed, state} = passed(state, how, test, value)
    {Term.all([element, passed]), state}
  end

  # -- Membership, search by key, length ---------------------------------------------------------

  # `list` is a list here. An improper one ends the search with an error.
  defp member(state, value, list) do
    case Value.elements(list) do
      nil ->
        {found, state} = State.apply_unknown(state, :member, :Bool, [value.term, list.term])
        state = state |> State.note_map(value) |> unfold_member(value, list, @looked_at)
        {improper, state} = improper(state, list)
        {result, state} = State.boolean(state, found)
        fails = Term.all([Term.negate(found), improper])
        {result, State.raise_if(state, fails, {:bad_argument, {:lists, :member, 2}})}

      elements ->
        state = Enum.reduce([value | elements], state, &State.note_map(&2, &1))
        State.boolean(state, elements |> Enum.map(&Value.same(value, &1)) |> Term.any())
    end
  end

  # Does the value end in something other than `[]`? A value that is not a list at all does.
  @doc "The condition that a value is no list, or one that does not end in `[]`."
  @spec improper(State.t(), Value.t()) :: {Term.t(), State.t()}
  def improper(state, %Value{known: {:list_of, _}}), do: {false, state}
  def improper(state, %Value{known: {:cons, _, tail}}), do: improper(state, tail)

  def improper(state, %Value{known: {:either, condition, yes, no}}) do
    {yes, state} = improper(state, yes)
    {no, state} = improper(state, no)
    {Term.if_then(condition, yes, no), state}
  end

  def improper(state, value) do
    if Value.kind(value) in [nil, :C] do
      {ends_badly, state} = State.apply_unknown(state, :improper, :Bool, [value.term])
      {rest, state} = State.apply_unknown(state, :improper, :Bool, [Term.field(:tl, value.term)])
      state = State.fact(state, Term.any([Value.is(:N, value), Value.is(:C, value), ends_badly]))

      state =
        State.fact(state, Term.any([Term.negate(Value.is(:N, value)), Term.negate(ends_badly)]))

      {ends_badly,
       State.fact(
         state,
         Term.any([Term.negate(Value.is(:C, value)), Term.equal(ends_badly, rest)])
       )}
    else
      {Value.kind(value) != :N, state}
    end
  end

  # member(x, [h | t]) is x === h or member(x, t). Said for the first few elements.
  defp unfold_member(state, _, _, 0), do: state

  defp unfold_member(state, value, list, left) do
    {found, state} = State.apply_unknown(state, :member, :Bool, [value.term, list.term])
    {head, tail, state} = Pattern.take_apart(state, list)
    {tail, state} = State.name_value(state, tail)
    {later, state} = State.apply_unknown(state, :member, :Bool, [value.term, tail.term])
    found_here = Term.all([Value.is(:C, list), Term.any([Value.same(value, head), later])])
    state = State.fact(state, Term.equal(found, found_here))
    if Value.kind(tail) == :N, do: state, else: unfold_member(state, value, tail, left - 1)
  end

  # The first tuple whose element at `index` is equal to the key with `==`.
  defp keyfind(state, key, index, list) do
    with {:literal, 1} <- index.known,
         elements when elements != nil <- Value.elements(list),
         {:ok, found} <- known_key(elements, key) do
      if found == nil, do: State.literal(state, false), else: {found, state}
    else
      _ -> open_keyfind(state, key, index, list)
    end
  end

  defp known_key(elements, key) do
    Enum.reduce_while(elements, {:ok, nil}, fn element, none ->
      same =
        case element.known do
          {:tuple, [first | _]} -> Primitives.loosely_same(first, key)
          _ -> :unknown
        end

      case same do
        true -> {:halt, {:ok, element}}
        false -> {:cont, none}
        _ -> {:halt, :unknown}
      end
    end)
  end

  defp open_keyfind(state, key, index, list) do
    {found, fails, state} = State.answer(state, {:lists, :keyfind}, [key, index, list])
    {no, state} = State.literal(state, false)
    first? = match?({:literal, 1}, index.known)

    # The VM looks at the position before the list, so an empty list does not make up for a wrong one. See SQ03-R55.
    {wrong, large} = position(index)
    {improper, state} = improper(state, list)
    fails = Term.any([wrong, Term.all([Term.any([large, improper]), fails])])

    has_key =
      if first? do
        first = Value.new({:th, [Term.field(:ts, found.term)]})
        Term.all([Term.is(:TC, Term.field(:ts, found.term)), Primitives.loosely_same(first, key)])
      else
        true
      end

    {of_type, state} =
      case list.known do
        {:list_of, type} -> Types.assume(state, type, found)
        _ -> {true, state}
      end

    hit = Term.all([Value.is(:T, found), has_key, of_type])
    state = State.fact(state, Term.any([fails, Value.same(found, no), hit]))
    state = State.fact(state, Term.any([Term.negate(Value.is(:N, list)), Value.same(found, no)]))
    {found, State.raise_if(state, fails, {:bad_argument, {:lists, :keyfind, 3}})}
  end

  # The conditions that a position is refused by every VM, and that it may be too large for some.
  defp position(%Value{known: {:literal, index}}) when is_integer(index),
    do: {index < 1, index > @last_position}

  defp position(index) do
    number = Term.field(:i, index.term)

    {Term.any([Term.negate(Value.is(:I, index)), {:<, [number, 1]}]),
     {:>, [number, @last_position]}}
  end

  @doc "`length/1`: a number that fits what is known about the first elements."
  @spec length(State.t(), Value.t()) :: Eval.result()
  def length(state, list) do
    case Value.elements(list) do
      nil ->
        {size, state} = size(state, list)
        {improper, state} = improper(state, list)
        {value, state} = State.name_value(state, Value.new({:I, [size]}))
        {value, State.raise_if(state, improper, {:bad_argument, {:erlang, :length, 1}})}

      elements ->
        State.literal(state, Kernel.length(elements))
    end
  end

  defp size(state, %Value{known: {:literal, []}}), do: {0, state}

  defp size(state, %Value{known: {:cons, _, tail}}) do
    {size, state} = size(state, tail)
    {{:+, [1, size]}, state}
  end

  defp size(state, list) do
    {size, state} = State.apply_unknown(state, :length, :Int, [list.term])
    {_, tail, state} = Pattern.take_apart(state, list)
    {rest, state} = State.apply_unknown(state, :length, :Int, [tail.term])
    state = State.fact(state, {:>=, [size, 0]})
    state = State.fact(state, {:>=, [rest, 0]})
    state = State.fact(state, Term.equal(Value.is(:N, list), {:=, [size, 0]}))

    {size,
     State.fact(state, Term.any([Term.negate(Value.is(:C, list)), {:=, [size, {:+, [1, rest]}]}]))}
  end
end
