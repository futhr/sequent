defmodule Sequent.Primitives.Sets do
  @moduledoc """
  Models of `:sets` and of `MapSet.new/1`. See `Sequent.Primitives`.

  Since Erlang/OTP 24 a set can be a map in which each element is a key with the value `[]`, and `MapSet` only makes such sets. For those,
  each function here is one step on a map. The older kind of set is a tuple, and nothing is said about it.
  """

  alias Sequent.Eval
  alias Sequent.Eval.Call
  alias Sequent.Primitives
  alias Sequent.State
  alias Sequent.Value

  @doc "What the function gives for these arguments, or `nil` when there is no model."
  @spec call(State.t(), mfa(), [Value.t()]) :: Eval.result() | nil
  def call(state, {:sets, :is_element, 2} = function, [_, set] = arguments),
    do: on_map(state, function, arguments, set, {:maps, :is_key, 2}, arguments)

  def call(state, {:sets, :add_element, 2} = function, [element, set] = arguments) do
    {empty, state} = State.literal(state, [])
    on_map(state, function, arguments, set, {:maps, :put, 3}, [element, empty, set])
  end

  def call(state, {:sets, :del_element, 2} = function, [_, set] = arguments),
    do: on_map(state, function, arguments, set, {:maps, :remove, 2}, arguments)

  def call(state, {:sets, :size, 1} = function, [set] = arguments),
    do: on_map(state, function, arguments, set, {:erlang, :map_size, 1}, arguments)

  def call(state, {MapSet, :new, 1}, [list]) do
    with elements when elements != nil <- Value.elements(list) do
      {empty, state} = State.literal(state, [])
      {set, state} = State.map(state, [])
      {set, state} = State.put(state, set, Enum.map(elements, &{&1, empty}))
      {pairs, state} = named(state, __struct__: MapSet, map: set)
      State.map(state, pairs)
    end
  end

  def call(_, _, _), do: nil

  # What is not certainly a map is left to the real function, of which nothing is known.
  defp on_map(state, {module, name, arity}, arguments, set, instead, changed) do
    State.branch(
      state,
      Value.is(:M, set),
      &Primitives.call(&1, instead, changed),
      &Call.unknown(&1, {state.side, module, name, arity}, arguments)
    )
  end

  defp named(state, fields) do
    Enum.map_reduce(fields, state, fn {key, value}, state ->
      {key, state} = State.literal(state, key)
      {value, state} = if is_struct(value), do: {value, state}, else: State.literal(state, value)
      {{key, value}, state}
    end)
  end
end
