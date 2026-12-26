defmodule Sequent.Primitives.Ranges do
  @moduledoc """
  Models of ranges whose bounds are not known. See `Sequent.Primitives`.

  `x in low..high` asks `Enum` whether a struct has a member. The struct belongs to Elixir, and what it answers can be read. The same goes for
  its size. A loop over such a range is not followed.
  """

  alias Sequent.Eval
  alias Sequent.Eval.Call
  alias Sequent.Program
  alias Sequent.State
  alias Sequent.Term
  alias Sequent.Types
  alias Sequent.Value

  # Structs that say by themselves what they hold, without going through all of it.
  @answering [Range, MapSet]

  @doc """
  What `Range.new/2` gives, which is also `first..last`.

  Without a step the range goes down when it has to. Elixir also prints a warning then, and that is left out here.
  """
  @spec new(State.t(), Value.t(), Value.t()) :: Eval.result()
  def new(state, first, last) do
    integers = Term.all([Value.is(:I, first), Value.is(:I, last)])
    [first_number, last_number] = for value <- [first, last], do: Term.field(:i, value.term)

    {up, state} = range(state, first, last, 1)
    {down, state} = range(state, first, last, -1)
    {value, state} = State.choose(state, {:<=, [first_number, last_number]}, up, down)
    {value, State.raise_if(state, Term.negate(integers), {:raises, {Range, :new, 2}})}
  end

  defp range(state, first, last, step) do
    pairs = [__struct__: Range, first: first, last: last, step: step]

    {pairs, state} =
      Enum.map_reduce(pairs, state, fn {key, value}, state ->
        {key, state} = State.literal(state, key)

        {value, state} =
          if is_struct(value), do: {value, state}, else: State.literal(state, value)

        {{key, value}, state}
      end)

    State.map(state, pairs)
  end

  @doc """
  Reads the code of a function of `Enum` for a struct that answers by itself, or gives `nil`. `collection` is the one of the
  arguments that is gone through.
  """
  @spec ask(State.t(), {atom(), arity()}, [Value.t()], Value.t()) :: Eval.result() | nil
  def ask(state, function, arguments, %Value{known: {:either, condition, yes, no}} = both) do
    if answers?(state, yes) and answers?(state, no) do
      with_one = fn state, one ->
        ask(state, function, Enum.map(arguments, &if(&1 == both, do: one, else: &1)), one)
      end

      State.branch(state, condition, &with_one.(&1, yes), &with_one.(&1, no))
    end
  end

  def ask(state, {name, arity}, arguments, collection) do
    if answers?(state, collection),
      do: Call.read(state, {state.side, Enum, name, arity}, arguments)
  end

  @doc "Does this call ask a struct for its size, or whether it has a member? Then there is no walk through a list."
  @spec counted?(State.t(), Program.function_id(), [Value.t()]) :: boolean()
  def counted?(state, {_, Enum, name, _}, arguments) when name in [:member?, :__in__, :count],
    do: Enum.any?(arguments, &answers?(state, &1))

  def counted?(_, _, _), do: false

  defp answers?(state, %Value{known: {:either, _, yes, no}}),
    do: answers?(state, yes) and answers?(state, no)

  defp answers?(state, value), do: Types.struct_of(state.program, value) in @answering
end
