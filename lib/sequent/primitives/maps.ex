defmodule Sequent.Primitives.Maps do
  @moduledoc "Models of `:maps`, and of `Access.get/2` and `/3`. See `Sequent.Primitives`."

  alias Sequent.Eval
  alias Sequent.Eval.Call
  alias Sequent.Eval.Handed
  alias Sequent.Primitives
  alias Sequent.State
  alias Sequent.Term
  alias Sequent.Value

  @doc "What the function gives for these arguments, or `nil` when there is no model."
  @spec call(State.t(), mfa(), [Value.t()]) :: Eval.result() | nil
  def call(state, {:maps, :is_key, 2}, [key, map]) do
    {present, _, state} = lookup(state, map, key)
    {value, state} = State.boolean(state, present)
    {value, needs_map(state, map)}
  end

  def call(state, {:maps, :get, 2}, [key, map]) do
    {present, value, state} = lookup(state, map, key)
    state = needs_map(state, map)
    {value, State.raise_if(state, Term.negate(present), {:no_key, key_name(key)})}
  end

  def call(state, {:maps, :get, 3}, [key, map, default]) do
    {present, value, state} = lookup(state, map, key)
    {value, state} = State.choose(state, present, value, default)
    {value, needs_map(state, map)}
  end

  def call(state, {:maps, :find, 2}, [key, map]) do
    {present, value, state} = lookup(state, map, key)
    {ok, state} = State.literal(state, :ok)
    {error, state} = State.literal(state, :error)

    {found, state} =
      if present == false, do: {error, state}, else: State.tuple(state, [ok, value])

    {value, state} = State.choose(state, present, found, error)
    {value, needs_map(state, map)}
  end

  def call(state, {:maps, :put, 3}, [key, value, map]) do
    state = state |> State.note_map(map) |> needs_map(map)
    State.put(state, map, [{key, value}])
  end

  def call(state, {:maps, :update, 3}, [key, value, map]) do
    {present, _, state} = lookup(state, map, key)

    state =
      state |> needs_map(map) |> State.raise_if(Term.negate(present), {:no_key, key_name(key)})

    State.put(state, map, [{key, value}])
  end

  def call(state, {:maps, :remove, 2}, [key, map]) do
    state = state |> State.note_map(map) |> needs_map(map)
    State.delete(state, map, key)
  end

  def call(state, {:maps, :take, 2}, [%Value{known: {:tuple, _}}, _]),
    do: {State.nothing(), State.raise_if(state, true, :not_a_list)}

  def call(state, {:maps, :merge, 2}, [left, right]) do
    state =
      state
      |> State.note_map(left)
      |> State.note_map(right)
      |> needs_map(left)
      |> needs_map(right)

    case right.known do
      {:map, fields} ->
        {pairs, state} =
          Enum.map_reduce(fields, state, fn {key, value}, state ->
            {key, state} = State.literal(state, key)
            {{key, value}, state}
          end)

        State.put(state, left, pairs)

      _ ->
        {merged, state} = State.apply_unknown(state, {:maps, :merge}, :V, [left.term, right.term])
        {merged, state} = State.name_value(state, Value.new(merged))
        state = State.note_unknown(state, {:call, {:maps, :merge, 2}})
        {merged, State.fact(state, Value.is(:M, merged))}
    end
  end

  def call(state, {:maps, :from_list, 1}, [list]) do
    with elements when elements != nil <- Value.elements(list),
         true <- Enum.all?(elements, &match?(%Value{known: {:tuple, [_, _]}}, &1)) do
      State.map(
        state,
        Enum.map(elements, fn %Value{known: {:tuple, [key, value]}} -> {key, value} end)
      )
    else
      _ -> nil
    end
  end

  def call(state, {:maps, name, 1}, [map]) when name in [:keys, :values, :to_list] do
    case pairs(state, map) do
      nil ->
        nil

      {pairs, state} ->
        case name do
          :keys -> State.list(state, Enum.map(pairs, &elem(&1, 0)))
          :values -> State.list(state, Enum.map(pairs, &elem(&1, 1)))
          :to_list -> tuples(state, pairs)
        end
    end
  end

  # `value[key]`: a map that is not a struct, a keyword list, or `nil`. A struct answers by its own rules.
  def call(state, {Access, :get, 2}, [container, key]) do
    {default, state} = State.literal(state, nil)
    call(state, {Access, :get, 3}, [container, key, default])
  end

  def call(state, {Access, :get, 3}, [%Value{known: {:either, condition, yes, no}}, key, default]) do
    State.branch(
      state,
      condition,
      &call(&1, {Access, :get, 3}, [yes, key, default]),
      &call(&1, {Access, :get, 3}, [no, key, default])
    )
  end

  def call(state, {Access, :get, 3}, [container, key, default]) do
    {name, state} = State.literal(state, :__struct__)
    {none, state} = State.literal(state, nil)
    {named?, struct, state} = lookup(state, container, name)

    plain_map =
      Term.all([Value.is(:M, container), Term.negate(Term.all([named?, Value.is(:A, struct)]))])

    State.branch(
      state,
      plain_map,
      &call(&1, {:maps, :get, 3}, [key, container, default]),
      fn state ->
        State.branch(
          state,
          Value.same(container, none),
          &{default, &1},
          &access_other(&1, container, key, default)
        )
      end
    )
  end

  def call(_, _, _), do: nil

  defp access_other(state, container, key, default) do
    keyword = Term.all([Primitives.list?(container), Value.is(:A, key)])

    State.branch(
      state,
      keyword,
      fn state ->
        {index, state} = State.literal(state, 1)

        {found, state} =
          Call.named(state, {state.side, :lists, :keyfind, 3}, [key, index, container])

        {no, state} = State.literal(state, false)
        value = Value.new({:th, [{:tt, [Term.field(:ts, found.term)]}]})
        missing = Value.same(found, no)
        pair = Sequent.Types.tuple_parts(found, 2).condition

        state =
          State.raise_if(
            state,
            Term.all([Term.negate(missing), Term.negate(pair)]),
            {:raises, {Access, :get, 3}}
          )

        State.choose(state, missing, default, value)
      end,
      fn state ->
        # The key can be a function.
        state = Handed.over(state, nil, [container, key, default])
        state = State.note_unknown(state, {:call, {Access, :get, 3}})
        {value, raises, state} = State.effect(state, {:access, :get}, [container, key, default])
        {value, State.raise_if(state, raises, {:unknown_call, {Access, :get, 3}})}
      end
    )
  end

  @doc """
  The keys and values of a map in the order in which the VM walks it, or `nil`.

  The order of atoms is not the same on every VM, so a map with several atom keys has no known order.
  """
  @spec pairs(State.t(), Value.t()) :: {[{Value.t(), Value.t()}], State.t()} | nil
  def pairs(state, %Value{known: {:map, fields}}) when not is_map_key(fields, :__struct__) do
    if map_size(fields) <= 1 or
         (map_size(fields) <= 32 and
            Enum.all?(Map.keys(fields), &(is_integer(&1) or is_binary(&1)))) do
      Enum.map_reduce(Enum.sort(fields), state, fn {key, value}, state ->
        {key, state} = State.literal(state, key)
        {{key, value}, state}
      end)
    end
  end

  def pairs(_, _), do: nil

  @doc "A list with a tuple for each pair."
  @spec tuples(State.t(), [{Value.t(), Value.t()}]) :: Eval.result()
  def tuples(state, pairs) do
    {tuples, state} =
      Enum.map_reduce(pairs, state, fn {key, value}, state -> State.tuple(state, [key, value]) end)

    State.list(state, tuples)
  end

  defp lookup(state, map, key), do: state |> State.note_map(map) |> State.lookup(map, key)

  defp needs_map(state, map),
    do: State.raise_if(state, Term.negate(Value.is(:M, map)), :not_a_map)

  defp key_name(key) do
    case Value.literal(key) do
      {:ok, name} -> {:known, name}
      :error -> :unknown
    end
  end
end
