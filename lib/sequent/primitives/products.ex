defmodule Sequent.Primitives.Products do
  @moduledoc """
  Adds facts about multiplication when both operands are symbolic.

  cvc5 knows sums well and products much less. It proves `p * q <= p * 100` for `q <= 100` alone, but gives up when the
  same product stands inside of `div(p * q, 100)`. That is how code writes a percentage.

  So one plain statement is said for each two products that share a factor: of two numbers, the larger one also has the
  larger product with a factor that is not negative.

      f >= 0 and a <= b implies f * a <= f * b

  A product with the number by which something is divided counts as well: for `div(p * q, 100)` that is `p * 100`.

  The statement holds for all integers, so it says nothing about the code. A test lets the engine prove it.
  """

  alias Sequent.State
  alias Sequent.Term

  # Pairs grow with the square of this.
  @most_products 6
  @most_divisors 2

  @doc "Notes that two integers are multiplied."
  @spec multiplied(State.t(), Term.t(), Term.t()) :: State.t()
  def multiplied(state, a, b) when is_integer(a) or is_integer(b), do: state

  def multiplied(%{equations: %{products: %{seen: seen, by: by}}} = state, a, b) do
    if {a, b} in seen or length(seen) == @most_products do
      state
    else
      state = put_in(state.equations.products.seen, [{a, b} | seen])
      state = Enum.reduce(seen, state, &compared(&2, {a, b}, &1))
      Enum.reduce(by, state, &with_divisor(&2, {a, b}, &1))
    end
  end

  @doc "Notes that something is divided by a number."
  @spec divided(State.t(), Term.t()) :: State.t()
  def divided(%{equations: %{products: %{seen: seen, by: by}}} = state, number)
      when is_integer(number) do
    if number <= 1 or number in by or length(by) == @most_divisors do
      state
    else
      state = put_in(state.equations.products.by, [number | by])
      Enum.reduce(seen, state, &with_divisor(&2, &1, number))
    end
  end

  def divided(state, _), do: state

  defp with_divisor(state, {a, b} = product, number) do
    state |> compared(product, {a, number}) |> compared(product, {b, number})
  end

  defp compared(state, {a, b} = one, {c, d} = other) do
    shared = [{a, c, b, d}, {a, d, b, c}, {b, c, a, d}, {b, d, a, c}]

    case Enum.find(shared, fn {factor, same, _, _} -> factor == same end) do
      {factor, _, x, y} when x != y ->
        state
        |> State.fact(larger(factor, {x, product(one)}, {y, product(other)}))
        |> State.fact(larger(factor, {y, product(other)}, {x, product(one)}))

      _ ->
        state
    end
  end

  defp product({a, b}), do: {:*, [a, b]}

  @doc false
  @spec larger(Term.t(), {Term.t(), Term.t()}, {Term.t(), Term.t()}) :: Term.t()
  def larger(factor, {x, with_x}, {y, with_y}) do
    Term.any([
      Term.negate({:>=, [factor, 0]}),
      Term.negate({:<=, [x, y]}),
      {:<=, [with_x, with_y]}
    ])
  end
end
