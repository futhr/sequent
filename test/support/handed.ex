defmodule Sequent.Test.Handed do
  @moduledoc """
  Functions that hand a function to somebody else, and that one calls something with a `@requires`.

  In each `false_` function the condition can be broken, although nothing raises. In each `true_` one it always holds, or there would
  have to be a mistake in the code that gets the function.
  """

  use Sequent

  @requires n > 0
  @spec half(integer()) :: integer()
  def half(n), do: div(n, 2)

  defp quiet(n), do: half(n)

  # -- To a library function ---------------------------------------------------------------------

  @spec false_map([integer()]) :: list()
  def false_map(list), do: Enum.map(list, fn n -> half(n) end)

  @spec true_map([pos_integer()]) :: list()
  def true_map(list), do: Enum.map(list, fn n -> half(n) end)

  @spec true_guarded([integer()]) :: list()
  def true_guarded(list), do: Enum.map(list, fn n -> if n > 0, do: half(n), else: 0 end)

  @spec false_capture([integer()]) :: list()
  def false_capture(list), do: Enum.sort_by(list, &half/1)

  @spec true_capture([pos_integer()]) :: list()
  def true_capture(list), do: Enum.sort_by(list, &half/1)

  @spec false_by_another([integer()]) :: list()
  def false_by_another(list), do: Enum.map(list, fn n -> quiet(n) end)

  @spec false_nested([[integer()]]) :: list()
  def false_nested(lists), do: Enum.map(lists, fn list -> Enum.map(list, fn n -> half(n) end) end)

  @spec true_nested([[pos_integer()]]) :: list()
  def true_nested(lists), do: Enum.map(lists, fn list -> Enum.map(list, fn n -> half(n) end) end)

  @spec false_reduce([integer()]) :: integer()
  def false_reduce(list), do: Enum.reduce(list, 0, fn n, sum -> sum + half(n) end)

  @spec true_reduce([pos_integer()]) :: integer()
  def true_reduce(list), do: Enum.reduce(list, 0, fn n, sum -> sum + half(n) end)

  @spec false_captured([integer()]) :: list()
  def false_captured(list) do
    function = fn n -> half(n) end
    Enum.map(list, fn n -> function.(n) + 1 end)
  end

  @spec true_captured([pos_integer()]) :: list()
  def true_captured(list) do
    function = fn n -> half(n) end
    Enum.map(list, fn n -> function.(n) + 1 end)
  end

  @spec false_outside([integer()], integer()) :: list()
  def false_outside(list, n), do: Enum.map(list, fn _ -> half(n) end)

  @spec true_outside([integer()], integer()) :: list()
  def true_outside(list, n), do: if(n > 0, do: Enum.map(list, fn _ -> half(n) end), else: [])

  # -- To a comprehension ------------------------------------------------------------------------

  @spec false_for([integer()]) :: list()
  def false_for(list), do: for(n <- list, do: half(n))

  @spec true_for([integer()]) :: list()
  def true_for(list), do: for(n <- list, n > 0, do: half(n))

  @spec false_for_reduce([integer()]) :: integer()
  def false_for_reduce(list) do
    for n <- list, reduce: 0 do
      sum -> sum + half(n)
    end
  end

  @spec false_for_bytes(binary()) :: list()
  def false_for_bytes(text), do: for(<<n <- text>>, do: half(n))

  # -- To code of the project --------------------------------------------------------------------

  @spec each([integer()], (integer() -> integer())) :: [integer()]
  def each([], _), do: []
  def each([first | rest], function), do: [function.(first) | each(rest, function)]

  @spec each_positive([pos_integer()], (pos_integer() -> integer())) :: [integer()]
  def each_positive([], _), do: []

  def each_positive([first | rest], function),
    do: [function.(first) | each_positive(rest, function)]

  @spec false_own([integer()]) :: list()
  def false_own(list), do: each(list, fn n -> half(n) end)

  @spec true_own([pos_integer()]) :: list()
  def true_own(list), do: each_positive(list, fn n -> half(n) end)

  # -- To nobody knows whom ----------------------------------------------------------------------

  @spec false_task(integer()) :: term()
  def false_task(n), do: Task.async(fn -> half(n) end)

  @spec true_task(pos_integer()) :: term()
  def true_task(n), do: Task.async(fn -> half(n) end)

  @spec false_send(integer()) :: term()
  def false_send(n), do: send(self(), {:run, fn -> half(n) end})

  @spec false_argument((term() -> term())) :: term()
  def false_argument(function), do: function.(fn n -> half(n) end)

  @spec false_stream([integer()]) :: term()
  def false_stream(list), do: Stream.map(list, fn n -> half(n) end)

  @spec false_result(integer()) :: (integer() -> integer())
  def false_result(_), do: fn n -> half(n) end

  @spec true_result(integer()) :: (pos_integer() -> integer())
  def true_result(_), do: fn n -> half(n) end

  @spec false_in_result(integer()) :: term()
  def false_in_result(_), do: {:ok, [half: &half/1]}

  @spec false_later(integer()) :: term()
  def false_later(a), do: fn b -> fn c -> half(a + b + c) end end
end
