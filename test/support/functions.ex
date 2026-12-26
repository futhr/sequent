defmodule Sequent.Test.Functions do
  @moduledoc """
  Functions as values: as an argument, in a field, as a result, and as a variable of a law.

  What starts with `true_` holds. What starts with `wrong_` does not, and differs from a true one in a single place.
  """

  use Sequent

  @spec my_map([integer()], (integer() -> integer())) :: [integer()]
  def my_map([], _), do: []
  def my_map([h | t], f), do: [f.(h) | my_map(t, f)]

  @spec ints?([term()]) :: boolean()
  def ints?([]), do: true
  def ints?([h | t]), do: is_integer(h) and ints?(t)

  law true_keeps_ints(xs :: [integer()], f :: (integer() -> integer())), do: ints?(my_map(xs, f))

  law true_ints(xs :: [integer()]), do: ints?(my_map(xs, fn n -> n + 1 end))

  law wrong_ints(xs :: [integer()]), do: ints?(my_map(xs, fn _ -> :no end))

  law wrong_raises(xs :: [integer()]), do: ints?(my_map(xs, fn n -> div(1, n) end))

  law wrong_arity(xs :: [integer()]), do: ints?(my_map(xs, fn a, b -> a + b end))

  @spec wrong_shape([integer()]) :: [integer()]
  def wrong_shape(xs), do: my_map(xs, fn _ -> :no end)

  @spec true_shape([integer()]) :: [integer()]
  def true_shape(xs), do: my_map(xs, fn n -> n + 1 end)

  @spec wrong_first([integer(), ...]) :: integer()
  def wrong_first(xs), do: hd(my_map(xs, fn _ -> :no end))

  @spec true_first([integer(), ...]) :: integer()
  def true_first(xs), do: hd(my_map(xs, fn n -> n + 1 end))

  @type state :: %{seen: integer(), step: (integer() -> integer())}

  @spec true_field(state(), integer()) :: state()
  def true_field(s, n), do: %{s | seen: n}

  @spec true_new(integer()) :: state()
  def true_new(n), do: %{seen: n, step: fn x -> x + n end}

  @spec wrong_new(integer()) :: state()
  def wrong_new(n), do: %{seen: n, step: fn x -> {x, n} end}

  @spec true_call(state()) :: integer()
  def true_call(s), do: s.step.(s.seen)

  @spec wrong_call(state()) :: integer()
  def wrong_call(s), do: s.step.(:no)

  @spec true_apply((integer() -> integer()), integer()) :: integer()
  def true_apply(f, n), do: f.(n)

  @spec wrong_apply((integer() -> integer()), integer()) :: atom()
  def wrong_apply(f, n), do: f.(n)

  @spec true_pass((integer() -> integer())) :: (integer() -> integer())
  def true_pass(f), do: f

  @spec true_wider((integer() -> pos_integer())) :: (pos_integer() -> integer())
  def true_wider(f), do: f

  @spec wrong_wider((pos_integer() -> integer())) :: (integer() -> integer())
  def wrong_wider(f), do: f

  @spec true_adder(integer()) :: (integer() -> integer())
  def true_adder(n), do: fn x -> x + n end

  @spec true_div(integer()) :: (integer() -> integer())
  def true_div(n), do: fn x -> div(x, n) end

  @spec wrong_half(integer()) :: (integer() -> integer())
  def wrong_half(n), do: fn x -> x / n end

  @spec true_capture() :: (integer(), integer() -> integer())
  def true_capture, do: &Kernel.+/2

  @spec true_any() :: (term() -> term())
  def true_any, do: fn x -> send(self(), x) end

  @spec true_effect() :: (integer() -> integer())
  def true_effect do
    fn x ->
      IO.puts("called")
      x
    end
  end

  # What the outside world says is not an integer each time.
  @spec wrong_world() :: (integer() -> integer())
  def wrong_world, do: fn x -> Process.get({:n, x}) end

  # The same question gave an integer before. The next time it can give something else.
  @spec wrong_later(integer()) :: (integer() -> integer())
  def wrong_later(n) do
    case Process.get({:n, n}) do
      found when is_integer(found) -> fn _ -> Process.get({:n, n}) end
      _ -> fn x -> x end
    end
  end

  @spec true_handed((integer() -> integer())) :: (integer() -> {integer(), integer()})
  def true_handed(f), do: fn x -> {x, f.(x)} end

  @spec wrong_handed((integer() -> integer())) :: (integer() -> {integer(), atom()})
  def wrong_handed(f), do: fn x -> {x, f.(x)} end

  @spec wrong_effect() :: (integer() -> integer())
  def wrong_effect, do: fn x -> send(self(), {:n, x}) end

  @type boom :: %{f: (integer() -> none())}

  # Nothing comes back from such a function. That must not make a failure before the call look impossible.
  @spec true_raises_before(boom(), integer()) :: none()
  def true_raises_before(b, n) do
    m = div(10, n)
    b.f.(m)
  end

  @spec wrong_boom(boom(), integer()) :: 1
  def wrong_boom(b, n) do
    _ = div(10, n)
    b.f.(n)
  rescue
    ArithmeticError -> 2
  end

  @spec true_zero(%{f: (-> integer())}) :: integer()
  def true_zero(m), do: m.f.()

  @spec wrong_zero(%{f: (-> integer())}) :: atom()
  def wrong_zero(m), do: m.f.()

  @type tree :: {tree(), integer(), tree()} | nil

  @spec true_tree(%{t: tree()}) :: tree()
  def true_tree(m),
    do:
      (case m.t do
         {l, _, _} -> l
         nil -> nil
       end)

  @spec true_all(integer()) :: [(integer() -> integer())]
  def true_all(n), do: [fn x -> x + n end, &abs/1]

  @spec wrong_all(integer()) :: [(integer() -> integer())]
  def wrong_all(n), do: [fn x -> x + n end, &Integer.to_string/1]
end
