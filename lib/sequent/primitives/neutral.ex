defmodule Sequent.Primitives.Neutral do
  @moduledoc """
  Sums with a zero and divisions by one, which the compiler of Erlang leaves out.

  It does so where it sees the zero or the one, and knows no more of the other value than that it is a number. For an integer
  nothing changes. For a float something does:

    * `0 + x` is `x`. For `-0.0` the sum would have been `0.0`.
    * `div(x, 1)` is `x`. The division would have raised.

  So the same expression can have two results. Which one it is depends on what the compiler knows at that place, which it can
  read off a condition such as `when n === 0` as well. That gives two cases here. Where nothing is said about the number, equal
  operands have equal results in all places. Anywhere else each place has an answer of its own.

  Seen with OTP 27, 28 and 29, in `eval_bif_1` of `beam_ssa_type`. OTP 29.2.1 no longer leaves out the zero. The version is not asked
  for here: a proof should hold for whoever runs the code.
  """

  alias Sequent.State
  alias Sequent.Term
  alias Sequent.Types
  alias Sequent.Value

  @most_steps 200

  # What takes a part out of a value.
  @parts [:th, :tt, :ts, :hd, :tl, :val, :cont, :m]

  # What puts a value together, or computes with it without a number of its own.
  @made [:I, :T, :C, :TC, :M, :mk, :some, :+, :-, :*]

  @doc """
  What a sum with a float gives.

  `other` is what `+` gives when it is really done, and `fails` the condition that it raises. With `==` both results are equal.
  """
  @spec sum(State.t(), atom(), {Value.t(), Value.t()}, Term.t(), Term.t()) ::
          {Term.t(), State.t()}
  def sum(state, :+, {x, y}, other, fails) do
    Enum.reduce([{x, y}, {y, x}], {other, state}, fn {zero, number}, {other, state} ->
      case left_out(state, zero, 0, number) do
        {false, _, state} ->
          {other, state}

        {fits, left_out, state} ->
          loose = for pair <- [[number.term, other], [other, number.term]], do: {:loose, pair}
          equal = Term.all([Term.negate(fails) | loose])

          {Term.if_then(left_out, number.term, other),
           State.fact(state, Term.any([Term.negate(fits), equal]))}
      end
    end)
  end

  def sum(state, _, _, other, _), do: {other, state}

  @doc "The condition that `div(x, y)` is left out, and gives `x`, although `x` is a float."
  @spec division(State.t(), Value.t(), Value.t()) :: {Term.t(), State.t()}
  def division(state, x, y) do
    {_, left_out, state} = left_out(state, y, 1, x)
    {left_out, state}
  end

  @doc "A call with known values whose result depends on what the compiler sees."
  @spec depends?(mfa(), [term()]) :: boolean()
  def depends?({:erlang, :+, 2}, [x, y]), do: (x === 0 and y === -0.0) or (x === -0.0 and y === 0)
  def depends?({:erlang, :div, 2}, [x, 1]), do: is_float(x)
  def depends?(_, _), do: false

  # Whether the values fit, and whether the operation is then left out.
  defp left_out(state, neutral, value, number) do
    number? = Types.other?(number, 0)

    case Term.all([
           Value.is(:I, neutral),
           Term.equal(Term.field(:i, neutral.term), value),
           number?
         ]) do
      false ->
        {false, false, state}

      fits ->
        {left_out, state} =
          if visible?(state, neutral.term),
            do: State.fresh(state, :Bool),
            else:
              State.apply_unknown(state, {:left_out, value}, :Bool, [neutral.term, number.term])

        {fits, Term.all([fits, left_out]), state}
    end
  end

  # Whether the compiler can know which number this is, from how it was made or from a condition on the way here.
  defp visible?(state, term) do
    context = %{
      made: for({:define, symbol, _, made} <- state.items, into: %{}, do: {symbol, made}),
      floats:
        for({{{_, {:float, _}}, _, _}, symbol} <- state.functions, into: MapSet.new(), do: symbol),
      said: MapSet.new()
    }

    context = Enum.reduce([state.raised | State.path(state)], context, &said/2)
    known(term, context, @most_steps) == 0
  end

  # Goes through a value and counts down. Zero means that something is known about it, or that it is too large to say.
  defp known(_, _, 0), do: 0
  defp known(number, _, _) when is_integer(number), do: 0
  defp known(term, _, left) when term in [:N, :TN, :none, :nomap], do: left - 1

  defp known({kind, [number]}, _, left) when kind in [:A, :B, :O] and is_integer(number),
    do: left - 1

  defp known({:x, number} = symbol, context, left) when is_integer(number) do
    cond do
      symbol in context.said -> 0
      made = context.made[symbol] -> known(made, context, left - 1)
      true -> left - 1
    end
  end

  # The result of a sum of floats is a float, and that is not a zero that is left out.
  defp known({{:f, _} = function, _}, context, left),
    do: if(function in context.floats, do: left - 1, else: 0)

  defp known({:i, [value]}, context, left), do: known(value, context, left - 1)
  defp known({:ite, [_, yes, no]}, context, left), do: all_known([yes, no], context, left)
  defp known({:select, [map, _]}, context, left), do: known(map, context, left - 1)
  defp known({:store, [map, _, value]}, context, left), do: all_known([map, value], context, left)

  defp known({part, [whole]} = term, context, left) when part in @parts do
    if said_of?(term, context) do
      0
    else
      case taken(term, context) do
        nil -> known(whole, context, left - 1)
        {_, terms} -> all_known(terms, context, left)
      end
    end
  end

  defp known({kind, parts}, context, left) when kind in @made, do: all_known(parts, context, left)
  defp known(_, _, _), do: 0

  defp all_known(terms, context, left), do: Enum.reduce(terms, left - 1, &known(&1, context, &2))

  # Collects the values and the parts of values that a condition is about. That something is a number does not say which.
  defp said({{:is, _}, _}, context), do: context
  defp said({:kind, _}, context), do: context
  defp said({:i, [value]}, context), do: said(value, context)

  defp said({{:f, _} = function, arguments}, context) do
    if function in context.floats, do: context, else: Enum.reduce(arguments, context, &said/2)
  end

  defp said({:x, number} = symbol, context) when is_integer(number) do
    made = context.made[symbol]

    if made == nil or symbol in context.said,
      do: note(context, symbol),
      else: said(made, note(context, symbol))
  end

  # A condition about a part is also one about what the part was made from, and about what decided that.
  defp said({part, [_]} = term, context) when part in @parts do
    if term in context.said do
      context
    else
      {conditions, terms} = taken(term, context) || {[], []}
      Enum.reduce(conditions ++ terms, note(context, term), &said/2)
    end
  end

  defp said({_, arguments}, context) when is_list(arguments),
    do: Enum.reduce(arguments, context, &said/2)

  defp said(_, context), do: context

  defp note(context, term), do: %{context | said: MapSet.put(context.said, term)}

  # What is said about the whole is said about each part.
  defp said_of?({part, [whole]} = term, context) when part in @parts,
    do: term in context.said or said_of?(whole, context)

  defp said_of?(term, context), do: term in context.said

  # A part of a value that was made here: what the part can be, and the conditions that decide it.
  defp taken({part, [whole]}, context) do
    case whole do
      {:x, _} ->
        if made = context.made[whole], do: branches(part, made)

      {:ite, _} ->
        branches(part, whole)

      {inner, [_]} when inner in @parts ->
        with {conditions, terms} <- taken(whole, context),
             do: {conditions, Enum.map(terms, &Term.field(part, &1))}

      _ ->
        nil
    end
  end

  defp branches(part, {:ite, [condition, yes, no]}),
    do: {[condition], [Term.field(part, yes), Term.field(part, no)]}

  defp branches(part, made), do: {[], [Term.field(part, made)]}
end
