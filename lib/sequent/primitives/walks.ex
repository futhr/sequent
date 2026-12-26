defmodule Sequent.Primitives.Walks do
  @moduledoc """
  Library functions that go through a collection, such as `Enum.map/2` and `Enum.max/1`.

  Their code is not read. It works for anything enumerable, and most of it has nothing to do with lists. What they do with a
  list is simple, and can be said without a loop, because each statement is about **one** element:

    * such a function can fail only if the function that it was given fails, for one of the elements;
    * each element of `Enum.filter(list, test)` is an element of `list` for which `test` was true;
    * `Enum.max(list)` is one of the elements of `list`;
    * if the start value of `Enum.reduce/3` has a type, and each step keeps it, then the result has it.

  The one element gets a name, and is otherwise unknown. So what is proved for it is proved for all of them.
  """

  alias Sequent.Eval
  alias Sequent.Eval.Call
  alias Sequent.Primitives.Lists
  alias Sequent.Program
  alias Sequent.State
  alias Sequent.Term
  alias Sequent.Types
  alias Sequent.Types.Form
  alias Sequent.Value

  @typedoc """
  What a function gets: an element, what another given function returned for one, or a value that is handed from step to step.
  One that gets nothing is called when the collection is empty.
  """
  @type gets :: [:element | {:result, non_neg_integer()} | :accumulator | :any]

  @typedoc "A function that is given: at which position, what it gets, and what it has to return."
  @type callback :: {non_neg_integer(), gets(), :any | :boolean | :list | Form.typed()}

  @binary {:form, {:bits, 0, 8}}
  @number {:form, {:union, [{:form, {:integer, nil, nil}}, {:form, :float}]}}
  @text {:form, {:union, [@binary, {:form, :atom}, @number]}}
  @pair {:form, {:tuple, [{:form, :any}, {:form, :any}]}}

  @element [:element]
  @two [:element, :element]
  @step [:element, :accumulator]

  # For each: where the collection is, and the functions that are given. Nothing else in them can fail. The two at the end of an
  # entry of `Enum.max/3` are the order, and what is called for an empty collection.
  @walks %{
    {Enum, :all?, 1} => {0, []},
    {Enum, :all?, 2} => {0, [{1, @element, :any}]},
    {Enum, :any?, 1} => {0, []},
    {Enum, :any?, 2} => {0, [{1, @element, :any}]},
    {Enum, :chunk_by, 2} => {0, [{1, @element, :any}]},
    {Enum, :count, 1} => {0, []},
    {Enum, :count, 2} => {0, [{1, @element, :any}]},
    {Enum, :dedup, 1} => {0, []},
    {Enum, :dedup_by, 2} => {0, [{1, @element, :any}]},
    {Enum, :drop_while, 2} => {0, [{1, @element, :any}]},
    {Enum, :each, 2} => {0, [{1, @element, :any}]},
    {Enum, :empty?, 1} => {0, []},
    {Enum, :filter, 2} => {0, [{1, @element, :any}]},
    {Enum, :find, 2} => {0, [{1, @element, :any}]},
    {Enum, :find, 3} => {0, [{2, @element, :any}]},
    {Enum, :find_index, 2} => {0, [{1, @element, :any}]},
    {Enum, :find_value, 2} => {0, [{1, @element, :any}]},
    {Enum, :find_value, 3} => {0, [{2, @element, :any}]},
    {Enum, :flat_map, 2} => {0, [{1, @element, :list}]},
    {Enum, :frequencies, 1} => {0, []},
    {Enum, :frequencies_by, 2} => {0, [{1, @element, :any}]},
    {Enum, :group_by, 2} => {0, [{1, @element, :any}]},
    {Enum, :group_by, 3} => {0, [{1, @element, :any}, {2, @element, :any}]},
    {Enum, :map, 2} => {0, [{1, @element, :any}]},
    {Enum, :max, 1} => {0, []},
    {Enum, :max, 3} => {0, [{1, @two, :boolean}, {2, [], :any}]},
    {Enum, :max_by, 4} =>
      {0, [{1, @element, :any}, {2, [{:result, 1}, {:result, 1}], :boolean}, {3, [], :any}]},
    {Enum, :member?, 2} => {0, []},
    {Enum, :min, 1} => {0, []},
    {Enum, :min, 3} => {0, [{1, @two, :boolean}, {2, [], :any}]},
    {Enum, :min_by, 4} =>
      {0, [{1, @element, :any}, {2, [{:result, 1}, {:result, 1}], :boolean}, {3, [], :any}]},
    {Enum, :product_by, 2} => {0, [{1, @element, {:form, {:integer, nil, nil}}}]},
    {Enum, :reject, 2} => {0, [{1, @element, :any}]},
    {Enum, :reverse, 1} => {0, []},
    {Enum, :sort, 1} => {0, []},
    {Enum, :sort, 2} => {0, [{1, @two, :boolean}]},
    {Enum, :sort_by, 2} => {0, [{1, @element, :any}]},
    {Enum, :sort_by, 3} =>
      {0, [{1, @element, :any}, {2, [{:result, 1}, {:result, 1}], :boolean}]},
    {Enum, :split_with, 2} => {0, [{1, @element, :any}]},
    {Enum, :sum_by, 2} => {0, [{1, @element, {:form, {:integer, nil, nil}}}]},
    {Enum, :take_while, 2} => {0, [{1, @element, :any}]},
    {Enum, :to_list, 1} => {0, []},
    {Enum, :uniq, 1} => {0, []},
    {Enum, :uniq_by, 2} => {0, [{1, @element, :any}]},
    {Enum, :with_index, 1} => {0, []},
    {Map, :new, 2} => {0, [{1, @element, @pair}]},
    {:lists, :all, 2} => {1, [{0, @element, :boolean}]},
    {:lists, :any, 2} => {1, [{0, @element, :boolean}]},
    {:lists, :delete, 2} => {1, []},
    {:lists, :dropwhile, 2} => {1, [{0, @element, :boolean}]},
    {:lists, :enumerate, 1} => {0, []},
    {:lists, :filter, 2} => {1, [{0, @element, :boolean}]},
    {:lists, :flatmap, 2} => {1, [{0, @element, :list}]},
    {:lists, :foreach, 2} => {1, [{0, @element, :any}]},
    {:lists, :last, 1} => {0, []},
    {:lists, :map, 2} => {1, [{0, @element, :any}]},
    {:lists, :max, 1} => {0, []},
    {:lists, :min, 1} => {0, []},
    {:lists, :partition, 2} => {1, [{0, @element, :boolean}]},
    {:lists, :reverse, 1} => {0, []},
    {:lists, :search, 2} => {1, [{0, @element, :boolean}]},
    {:lists, :sort, 1} => {0, []},
    {:lists, :sort, 2} => {1, [{0, @two, :boolean}]},
    {:lists, :splitwith, 2} => {1, [{0, @element, :boolean}]},
    {:lists, :takewhile, 2} => {1, [{0, @element, :boolean}]},
    {:lists, :uniq, 1} => {0, []},
    {:lists, :uniq, 2} => {1, [{0, @element, :any}]},
    {:lists, :usort, 1} => {0, []}
  }

  # These fail for an empty collection as well.
  @not_for_empty [
    {Enum, :max, 1},
    {Enum, :min, 1},
    {:lists, :last, 1},
    {:lists, :max, 1},
    {:lists, :min, 1}
  ]

  # These hand a value from step to step, or can fail in another way as well. Here it is only said what they give to a function.
  @others %{
    {Enum, :flat_map_reduce, 3} => {0, [{2, @step, :any}]},
    {Enum, :into, 3} => {0, [{2, @element, :any}]},
    {Enum, :map_every, 3} => {0, [{2, @element, :any}]},
    {Enum, :map_join, 3} => {0, [{2, @element, @text}]},
    {Enum, :map_reduce, 3} => {0, [{2, @step, :any}]},
    {Enum, :min_max_by, 4} => {0, [{1, @element, :any}]},
    {Enum, :reduce, 2} => {0, [{1, @step, :any}]},
    {Enum, :reduce, 3} => {0, [{2, @step, :any}]},
    {Enum, :reduce_while, 3} => {0, [{2, @step, :any}]},
    {Enum, :scan, 2} => {0, [{1, @step, :any}]},
    {Enum, :scan, 3} => {0, [{2, @step, :any}]},
    {Enum, :with_index, 2} => {0, [{1, [:element, :any], :any}]},
    {MapSet, :new, 2} => {0, [{1, @element, :any}]},
    {:lists, :filtermap, 2} => {1, [{0, @element, :any}]},
    {:lists, :foldl, 3} => {2, [{0, @step, :any}]},
    {:lists, :foldr, 3} => {2, [{0, @step, :any}]},
    {:lists, :mapfoldl, 3} => {2, [{0, @step, :any}]},
    {:lists, :mapfoldr, 3} => {2, [{0, @step, :any}]}
  }

  @doc "The functions about which `failure/4` says something. For tests."
  @spec all() :: %{mfa() => {non_neg_integer(), [callback()]}}
  def all, do: @walks

  @doc """
  What a library function gives to the function at this position: where the collection is, and what the function gets.

      iex> Sequent.Primitives.Walks.gives({Enum, :reduce, 3}, 2)
      {0, [:element, :accumulator]}
      iex> Sequent.Primitives.Walks.gives({Enum, :reduce, 3}, 1)
      nil
  """
  @spec gives(mfa(), non_neg_integer()) :: {non_neg_integer(), gets()} | nil
  def gives(function, at) do
    with {collection, callbacks} <- @walks[function] || @others[function],
         {_, gets, _} <- List.keyfind(callbacks, at, 0),
         do: {collection, gets}
  end

  @doc "All functions that `gives/2` knows, with the positions of what they are given. For tests."
  @spec given() :: %{mfa() => {non_neg_integer(), [callback()]}}
  def given, do: Map.merge(@others, @walks)

  # -- Failing -----------------------------------------------------------------------------------

  @doc """
  Says when such a function cannot fail, given the condition that it does fail.

  If the collection is a proper list, or for `Enum` a map that is not a struct, then the only thing that can go wrong is a
  given function. It fails for some element, or it returns something that is not allowed. That element gets a name, and the
  function is read for it.
  """
  @spec failure(State.t(), mfa(), [Value.t()], Term.t()) :: State.t()
  def failure(state, {Enum, :map_join, 3}, [collection, joiner, function], fails) do
    {text?, _, state} = Types.goal(state, @binary, joiner)
    where = {collection, [{function, @element, @text}]}
    otherwise = Term.any([Term.negate(fails), Term.negate(text?)])
    walk(state, Enum, where, [collection, joiner, function], &Term.any([otherwise, &1]))
  end

  def failure(state, {module, _, _} = function, arguments, fails)
      when is_map_key(@walks, function) do
    {position, callbacks} = @walks[function]

    given =
      for {at, gets, returns} <- callbacks,
          argument = Enum.at(arguments, at),
          not order?(function, argument),
          do: {argument, gets, returns}

    collection = Enum.at(arguments, position)
    empty? = function in @not_for_empty and Term.negate(Value.is(:C, collection))
    otherwise = Term.any([Term.negate(fails), empty?])
    walk(state, module, {collection, given}, arguments, &Term.any([otherwise, &1]))
  end

  def failure(state, _, _, _), do: state

  # The order can be given by its name, but only for these.
  defp order?({Enum, name, _}, %Value{known: {:literal, order}}) when name in [:sort, :sort_by],
    do: order in [:asc, :desc]

  defp order?(_, _), do: false

  # `said` makes the fact out of the condition that the walk itself goes wrong.
  defp walk(state, module, {collection, callbacks}, arguments, said) do
    {walked, state} =
      Lists.walkable(state, if(module == :lists, do: :lists, else: Enum), collection)

    {causes, state} =
      if walked == false,
        do: {[], state},
        else: Enum.map_reduce(callbacks, state, &cause(&2, collection, arguments, &1))

    State.fact(state, said.(Term.any([Term.negate(walked) | causes])))
  end

  # Most of these functions look at how many arguments a given function takes before they look at the collection. So a wrong
  # one also fails for an empty list.
  defp cause(state, collection, arguments, {function, gets, _} = callback) do
    {right?, state} = Types.function?(state, function, length(gets))
    {failed, state} = failed(state, collection, arguments, callback)
    {Term.any([Term.negate(right?), failed]), state}
  end

  defp failed(state, collection, _, {function, [], _}) do
    {_, raised, state} = Call.aside(state, function, [])
    # A map with nothing in it is not looked at.
    {Term.all([Term.negate(Value.is(:C, collection)), raised]), state}
  end

  defp failed(state, collection, arguments, {function, gets, returns}) do
    {values, possible, state} = inputs(state, collection, arguments, gets)
    {value, raised, state} = Call.aside(state, function, values)
    {wrong, state} = wrong(state, returns, value)
    {Term.all([possible, Term.any([raised, wrong])]), state}
  end

  @doc "Values that stand for what a function gets, and the condition that it can get them. What is handed on can be anything."
  @spec inputs(State.t(), Value.t(), [Value.t()], [atom() | tuple()]) ::
          {[Value.t()], Term.t(), State.t()}
  def inputs(state, collection, arguments, gets) do
    {values, {conditions, state}} =
      Enum.map_reduce(gets, {[], state}, fn get, {conditions, state} ->
        {value, possible, state} = input(state, collection, arguments, get)
        {value, {[possible | conditions], state}}
      end)

    {values, Term.all(conditions), state}
  end

  defp input(state, collection, _, :element), do: Lists.some_element(state, collection)

  defp input(state, collection, arguments, {:result, at}) do
    {element, possible, state} = Lists.some_element(state, collection)
    {value, raised, state} = Call.aside(state, Enum.at(arguments, at), [element])
    {value, Term.all([possible, Term.negate(raised)]), state}
  end

  defp input(state, _, _, _) do
    {symbol, state} = State.fresh(state, :V)
    {Value.new(symbol), true, state}
  end

  defp wrong(state, :any, _), do: {false, state}
  defp wrong(state, :boolean, value), do: {Term.negate(Types.boolean?(value)), state}
  defp wrong(state, :list, value), do: Lists.improper(state, value)

  defp wrong(state, type, value) do
    {fits, _, state} = Types.goal(state, type, value)
    {Term.negate(fits), state}
  end

  # -- What comes out ----------------------------------------------------------------------------

  # The elements of the result are elements of the collection.
  @same %{
    {Enum, :dedup, 1} => 0,
    {Enum, :dedup_by, 2} => 0,
    {Enum, :drop, 2} => 0,
    {Enum, :drop_every, 2} => 0,
    {Enum, :drop_while, 2} => 0,
    {Enum, :reverse, 1} => 0,
    {Enum, :slice, 2} => 0,
    {Enum, :slice, 3} => 0,
    {Enum, :sort, 1} => 0,
    {Enum, :sort, 2} => 0,
    {Enum, :sort_by, 2} => 0,
    {Enum, :sort_by, 3} => 0,
    {Enum, :take, 2} => 0,
    {Enum, :take_every, 2} => 0,
    {Enum, :to_list, 1} => 0,
    {Enum, :uniq, 1} => 0,
    {Enum, :uniq_by, 2} => 0,
    {List, :delete_at, 2} => 0,
    {:lists, :delete, 2} => 1,
    {:lists, :droplast, 1} => 0,
    {:lists, :dropwhile, 2} => 1,
    {:lists, :nthtail, 2} => 1,
    {:lists, :reverse, 1} => 0,
    {:lists, :sort, 1} => 0,
    {:lists, :sort, 2} => 1,
    {:lists, :sublist, 2} => 0,
    {:lists, :sublist, 3} => 0,
    {:lists, :uniq, 1} => 0,
    {:lists, :uniq, 2} => 1,
    {:lists, :usort, 1} => 0
  }

  # The elements are made from those of a collection: how, where the collection is, and where the function is.
  @made %{
    {Enum, :filter, 2} => {:kept, 0, 1},
    {Enum, :flat_map, 2} => {:joined, 0, 1},
    {Enum, :map, 2} => {:each, 0, 1},
    {Enum, :reject, 2} => {:left, 0, 1},
    {Enum, :take_while, 2} => {:kept, 0, 1},
    {:lists, :filter, 2} => {:kept, 1, 0},
    {:lists, :flatmap, 2} => {:joined, 1, 0},
    {:lists, :map, 2} => {:each, 1, 0},
    {:lists, :takewhile, 2} => {:kept, 1, 0}
  }

  # Two lists: those for which the function is true, and the others.
  @parted [{Enum, :split_with, 2}, {:lists, :partition, 2}]

  # The result is an element of the collection, or something else: an argument, or what a function without arguments returns.
  @chosen %{
    {Enum, :at, 3} => {0, {:argument, 2}},
    {Enum, :fetch!, 2} => {0, nil},
    {Enum, :find, 3} => {0, {:argument, 1}},
    {Enum, :max, 1} => {0, nil},
    {Enum, :max, 3} => {0, {:result, 2}},
    {Enum, :max_by, 4} => {0, {:result, 3}},
    {Enum, :min, 1} => {0, nil},
    {Enum, :min, 3} => {0, {:result, 2}},
    {Enum, :min_by, 4} => {0, {:result, 3}},
    {List, :last, 2} => {0, {:argument, 1}},
    {:lists, :last, 1} => {0, nil},
    {:lists, :max, 1} => {0, nil},
    {:lists, :min, 1} => {0, nil},
    {:lists, :nth, 2} => {1, nil}
  }

  @doc "Lists of functions about whose results `result/5` says something. For tests."
  @spec results() :: %{same: map(), made: map(), parted: [mfa()], chosen: map()}
  def results, do: %{same: @same, made: @made, parted: @parted, chosen: @chosen}

  @doc "What is known about the result of such a function, given the condition that it fails. The function must be pure."
  @spec result(State.t(), mfa(), [Value.t()], Value.t(), Term.t()) :: {Value.t(), State.t()}
  def result(state, function, arguments, value, _) when is_map_key(@same, function) do
    case Enum.at(arguments, @same[function]) do
      %Value{known: {:list_of, _} = known} -> {%{value | known: known}, state}
      collection -> {listed(state, collection, value), state}
    end
  end

  def result(state, function, arguments, value, _) when is_map_key(@made, function) do
    {how, collection, at} = @made[function]
    {made(how, Enum.at(arguments, collection), Enum.at(arguments, at), value), state}
  end

  def result(state, {module, _, _} = function, arguments, value, fails)
      when function in @parted do
    [collection, test] = if module == Enum, do: arguments, else: Enum.reverse(arguments)
    {two?, kept, left} = pair(value)
    parts = [made(:kept, collection, test, kept), made(:left, collection, test, left)]
    state = State.fact(state, Term.any([fails, two?]))
    {%{value | known: {:tuple, parts}}, state}
  end

  def result(state, function, arguments, value, fails) when is_map_key(@chosen, function) do
    {position, otherwise} = @chosen[function]
    {other, state} = other(state, otherwise, arguments, value)
    {element, state} = element(state, function, arguments, Enum.at(arguments, position), value)
    {value, State.fact(state, Term.any([fails, other, element]))}
  end

  # The keys, the values and the pairs of a map.
  def result(state, {module, name, 1}, [map], value, _)
      when module in [Map, :maps] and name in [:keys, :values, :to_list] do
    case {name, Types.pair(state.program, map)} do
      {_, nil} ->
        {value, state}

      {:keys, {key, _}} ->
        {%{value | known: {:list_of, key}}, state}

      {:values, {_, type}} ->
        {%{value | known: {:list_of, type}}, state}

      {:to_list, {key, type}} ->
        {%{value | known: {:list_of, {:form, {:tuple, [key, type]}}}}, state}
    end
  end

  def result(state, {Enum, :with_index, 1}, [collection], value, _),
    do: {in_tuples(value, collection, {:form, {:integer, 0, nil}}), state}

  def result(state, {Enum, :with_index, 2}, [collection, start], value, _) do
    case {start.known, Value.kind(start)} do
      {{:literal, number}, :I} ->
        {in_tuples(value, collection, {:form, {:integer, number, nil}}), state}

      {_, :I} ->
        {in_tuples(value, collection, {:form, {:integer, nil, nil}}), state}

      _ ->
        {value, state}
    end
  end

  # The lists in a list become one.
  def result(state, {module, name, 1}, [lists], value, _)
      when {module, name} in [{Enum, :concat}, {:lists, :append}] do
    with type when type != nil <- Value.type_of_elements(lists),
         {:list, element, _} <- Form.of(state.program, type) do
      {%{value | known: {:list_of, element}}, state}
    else
      _ -> {value, state}
    end
  end

  def result(state, function, [first, second], value, _)
      when function in [{Enum, :concat, 2}, {:erlang, :++, 2}, {:lists, :append, 2}] do
    with first when first != nil <- Value.type_of_elements(first),
         second when second != nil <- Value.type_of_elements(second) do
      type = if first == second, do: first, else: {:form, {:union, [first, second]}}
      {%{value | known: {:list_of, type}}, state}
    else
      _ -> {value, state}
    end
  end

  # Parts of a list, each of them a list.
  def result(state, {Enum, name, arity}, [collection | _], value, _)
      when {name, arity} in [chunk_by: 2, chunk_every: 2, chunk_every: 3, chunk_every: 4] do
    case Value.type_of_elements(collection) do
      nil -> {value, state}
      type -> {%{value | known: {:list_of, {:form, {:list, type, false}}}}, state}
    end
  end

  def result(state, {Enum, :zip, 2}, [first, second], value, _),
    do: {in_tuples(value, first, Value.type_of_elements(second) || {:form, :any}), state}

  def result(state, _, _, value, _), do: {value, state}

  defp made(how, collection, function, value),
    do: %{value | known: {:list_of, {:form, {:made, how, collection, function}}}}

  # A map gives its pairs.
  defp listed(state, collection, value) do
    case Types.pair(state.program, collection) do
      nil -> value
      {key, type} -> %{value | known: {:list_of, {:form, {:tuple, [key, type]}}}}
    end
  end

  # Pairs of an element and something of this type.
  defp in_tuples(value, list, second) do
    first = Value.type_of_elements(list) || {:form, :any}
    %{value | known: {:list_of, {:form, {:tuple, [first, second]}}}}
  end

  defp other(state, nil, _, _), do: {false, state}

  defp other(state, {:argument, at}, arguments, value),
    do: {Value.same(value, Enum.at(arguments, at)), state}

  defp other(state, {:result, at}, arguments, value) do
    {given, raised, state} = Call.aside(state, Enum.at(arguments, at), [])
    {Term.all([Term.negate(raised), Value.same(value, given)]), state}
  end

  defp element(state, {Enum, :find, 3}, [_, _, function], collection, value) do
    {element, state} = Lists.element(state, collection, value)
    {passed, raised, state} = Call.aside(state, function, [value])
    {Term.all([element, Term.negate(raised), Value.truthy(passed)]), state}
  end

  defp element(state, _, _, collection, value), do: Lists.element(state, collection, value)

  # -- From step to step -------------------------------------------------------------------------

  # Where the collection, the start value and the function are, and in which form the function gives the next value.
  @folds %{
    {Enum, :map_reduce, 3} => {0, 1, 2, :second},
    {Enum, :reduce, 2} => {0, nil, 1, :all},
    {Enum, :reduce, 3} => {0, 1, 2, :all},
    {Enum, :reduce_while, 3} => {0, 1, 2, :halting},
    {:lists, :foldl, 3} => {2, 1, 0, :all},
    {:lists, :foldr, 3} => {2, 1, 0, :all},
    {:lists, :mapfoldl, 3} => {2, 1, 0, :second},
    {:lists, :mapfoldr, 3} => {2, 1, 0, :second}
  }

  # These are such functions with a step of their own: they add up or multiply.
  @totals %{
    {Enum, :product, 1} => {:*, 1},
    {Enum, :product_by, 2} => {:*, 1},
    {Enum, :sum, 1} => {:+, 0},
    {Enum, :sum_by, 2} => {:+, 0},
    {:lists, :sum, 1} => {:+, 0}
  }

  @doc "The functions about which `fold/5` says something. For tests."
  @spec folds() :: %{mfa() => tuple()}
  def folds, do: @folds

  @doc """
  What is said about a function that hands a value from step to step.

  Take any type. If the start value has it, and if no step fails or leaves it, then the whole does not fail and gives a
  value of this type. Turned around: if it does fail, or gives something else, then there is a first step that got a value of the
  type and failed or gave something else. That step gets a name.

  This holds for every type. Two are tried: what kind of value the start value is, and what the function that is being read
  says that it returns. For a sum it is also tried whether it stays at zero or above.
  """
  @spec fold(State.t(), mfa(), [Value.t()], Value.t(), Term.t()) :: State.t()
  def fold(state, {module, _, _} = function, arguments, value, fails)
      when is_map_key(@folds, function) do
    {collection, start, step, form} = @folds[function]
    [collection, step] = for at <- [collection, step], do: Enum.at(arguments, at)
    start = if start, do: Enum.at(arguments, start)
    first = if start, do: Types.kind_of(start), else: {:form, :any}
    {walked, state} = Lists.walkable(state, module, collection)
    {right?, state} = Types.function?(state, step, 2)
    walked = Term.all([walked, right?])

    if walked == false or not Eval.pure_function?(state, step),
      do: state,
      else:
        steps(
          state,
          {collection, start, step, form},
          [first | declared(state)],
          {value, Term.negate(fails), walked}
        )
  end

  # Whether a sum fails depends on the given function too. That is said by `failure/4`.
  def fold(state, {module, _, _} = function, [collection | given], value, fails)
      when is_map_key(@totals, function) do
    {operation, start} = @totals[function]
    {start, state} = State.literal(state, start)
    step = %{start | known: {:function, {:capture, {:new, :erlang, operation, 2}}}}
    {walked, state} = Lists.walkable(state, module, collection)
    parts = Enum.reduce(given, collection, &made(:each, &2, &1, &2))

    if walked == false,
      do: state,
      else:
        steps(
          state,
          {parts, start, step, :all},
          [{:form, {:integer, 0, nil}} | declared(state)],
          {value, true, Term.all([walked, Term.negate(fails)])}
        )
  end

  def fold(state, _, _, _, _), do: state

  # `fine` is what else is said when no step goes wrong.
  defp steps(state, {collection, start, step, form}, types, {value, fine, walked}) do
    types
    |> Enum.uniq_by(&Form.of(state.program, &1))
    |> Enum.reduce(state, fn type, state ->
      {starts_wrong, state} = starts_wrong(state, type, start, collection)
      {first_wrong, state} = first_wrong(state, type, {collection, step, form})
      {kept, state} = kept(state, type, value, form)
      right = Term.all([fine, kept])
      State.fact(state, Term.any([Term.negate(walked), starts_wrong, right, first_wrong]))
    end)
  end

  # Without a start value, the first element is it.
  defp starts_wrong(state, type, nil, collection) do
    {element, possible, state} = Lists.some_element(state, collection)
    {fits, _, state} = Types.goal(state, type, element)

    {Term.any([Term.negate(Value.is(:C, collection)), Term.all([possible, Term.negate(fits)])]),
     state}
  end

  defp starts_wrong(state, type, start, _) do
    {fits, _, state} = Types.goal(state, type, start)
    {Term.negate(fits), state}
  end

  defp first_wrong(state, type, {collection, step, form}) do
    {element, possible, state} = Lists.some_element(state, collection)
    {before, fits, state} = Types.some(state, type)
    {value, raised, state} = Call.aside(state, step, [element, before])
    {allowed, next, state} = next(state, value, form)
    {fits_after, _, state} = Types.goal(state, type, next)
    wrong = Term.any([raised, Term.negate(allowed), Term.negate(fits_after)])
    {Term.all([possible, fits, wrong]), state}
  end

  defp next(state, value, :all), do: {true, value, state}

  defp next(state, value, form) do
    {two?, first, second} = pair(value)
    {tag, state} = if form == :halting, do: tag(state, first), else: {true, state}
    {Term.all([two?, tag]), second, state}
  end

  defp tag(state, value) do
    {continue, state} = State.literal(state, :cont)
    {halt, state} = State.literal(state, :halt)
    {Term.any([Value.same(value, continue), Value.same(value, halt)]), state}
  end

  # The condition that a value is a pair, and its two parts.
  defp pair(%Value{known: {:tuple, [first, second]}}), do: {true, first, second}

  defp pair(value) do
    %{condition: two?, values: [first, second]} = Types.tuple_parts(value, 2)
    {Term.all([Value.is(:T, value), two?]), first, second}
  end

  defp kept(state, type, value, :second) do
    {two?, _, second} = pair(value)
    {fits, state} = Types.assume(state, type, second)
    {Term.all([two?, fits]), state}
  end

  defp kept(state, type, value, _), do: Types.assume(state, type, value)

  defp declared(state) do
    with [%{function: {side, module, _, _} = function} | _] <- state.stack,
         [{_, result, bounds}] <- Program.signatures(state.program, function),
         do: [{result, Form.scope(side, module, bounds)}],
         else: (_ -> [])
  end
end
