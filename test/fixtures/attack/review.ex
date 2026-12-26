defmodule Sequent.Attack.Review do
  @spec grow(integer()) :: integer()
  def grow(n), do: grow(n) + 1

  @spec same(integer()) :: integer()
  def same(n), do: n

  # Ends only where its `@spec` says so.
  @spec down(non_neg_integer()) :: integer()
  def down(0), do: 0
  def down(n), do: down(n - 1)

  @spec half(pos_integer()) :: integer()
  def half(n), do: div(10, n)

  # Each of these two calls the other one.
  @spec ping(integer()) :: integer()
  def ping(n), do: pong(n) + 1

  @spec pong(integer()) :: integer()
  def pong(n), do: ping(n)

  # The loop goes through a function that is handed on.
  @spec each([integer()]) :: [integer()]
  def each(xs), do: Enum.map(xs, fn _ -> hd(each(xs)) + 1 end)
end

defmodule Sequent.Attack.Review.Laws do
  alias Sequent.Attack.Review

  def inputs do
    [
      loop_equals_itself: [1],
      loop_unused: [1],
      loop_or: [1],
      loop_as_argument: [1],
      condition_first: [-5],
      condition_last: [-5],
      outside_the_spec: [-5],
      callee_outside_its_spec: [0],
      bits: [<<1::1>>],
      loop_through_two: [1_000_001],
      loop_through_a_closure: [Enum.to_list(1..1_001)]
    ]
  end

  # These four never return.
  @spec loop_equals_itself(integer()) :: boolean()
  def loop_equals_itself(n), do: Review.grow(n) == Review.grow(n)

  @spec loop_unused(integer()) :: boolean()
  def loop_unused(n) do
    _ = Review.grow(n)
    true
  end

  @spec loop_or(integer()) :: boolean()
  def loop_or(n), do: Review.grow(n) >= 0 or Review.grow(n) < 0

  @spec loop_as_argument(integer()) :: boolean()
  def loop_as_argument(n), do: Review.same(Review.grow(n)) == Review.grow(n)

  @spec condition_first(integer()) :: boolean()
  def condition_first(n), do: n >= 0 and Review.down(n) == 0

  # The same, but the loop comes before the condition.
  @spec condition_last(integer()) :: boolean()
  def condition_last(n), do: Review.down(n) == 0 and n >= 0

  @spec outside_the_spec(integer()) :: boolean()
  def outside_the_spec(n), do: Review.down(n) == 0

  @spec callee_outside_its_spec(integer()) :: boolean()
  def callee_outside_its_spec(n), do: Review.half(n) <= 10

  @spec bits(term()) :: boolean()
  def bits(x), do: is_binary(x) == is_bitstring(x)

  # These two go wrong only for inputs that nobody tries.
  @spec loop_through_two(integer()) :: boolean()
  def loop_through_two(n), do: if(n > 1_000_000, do: Review.ping(n) == 7, else: true)

  @spec loop_through_a_closure([integer()]) :: boolean()
  def loop_through_a_closure(xs),
    do: if(length(xs) > 1_000, do: Review.each(xs) == [], else: true)
end
