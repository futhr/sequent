defmodule Sequent.Test.Loops do
  @moduledoc """
  Functions that call themselves. The first word of a name says what the sweep must answer for "never raises".

  `ends` is `proved`: the function ends for all arguments that its `@spec` allows, and an induction shows it. `trap` must
  never be `proved`, because the function runs forever or raises for some of them. `later` ends, but is beyond the
  measures that are tried.
  """

  @type tree :: nil | {tree(), integer(), tree()}

  # -- These end ---------------------------------------------------------------------------------

  @spec ends_count([term()]) :: non_neg_integer()
  def ends_count([]), do: 0
  def ends_count([_ | rest]), do: 1 + ends_count(rest)

  @spec ends_sum([integer()]) :: integer()
  def ends_sum([]), do: 0
  def ends_sum([first | rest]), do: first + ends_sum(rest)

  @spec ends_double([integer()]) :: [integer()]
  def ends_double([]), do: []
  def ends_double([first | rest]), do: [2 * first | ends_double(rest)]

  @spec ends_pick([pos_integer()], integer()) :: [pos_integer()]
  def ends_pick([], _), do: []

  def ends_pick([size | rest], limit) when size <= limit,
    do: [size | ends_pick(rest, limit - size)]

  def ends_pick([_ | rest], limit), do: ends_pick(rest, limit)

  @spec ends_down(integer()) :: :done
  def ends_down(n) when n > 0, do: ends_down(n - 1)
  def ends_down(_), do: :done

  @spec ends_down_to_zero(non_neg_integer()) :: :done
  def ends_down_to_zero(0), do: :done
  def ends_down_to_zero(n), do: ends_down_to_zero(n - 1)

  @spec ends_up(integer(), integer()) :: :done
  def ends_up(n, limit) when n < limit, do: ends_up(n + 1, limit)
  def ends_up(_, _), do: :done

  @spec ends_merge([integer()], [integer()]) :: [integer()]
  def ends_merge([], list), do: list
  def ends_merge(list, []), do: list
  def ends_merge([a | rest], [b | _] = list) when a <= b, do: [a | ends_merge(rest, list)]
  def ends_merge(list, [b | rest]), do: [b | ends_merge(list, rest)]

  @spec ends_reverse([integer()], [integer()]) :: [integer()]
  def ends_reverse([], done), do: done
  def ends_reverse([first | rest], done), do: ends_reverse(rest, [first | done])

  @spec ends_halves(non_neg_integer()) :: non_neg_integer()
  def ends_halves(0), do: 0
  def ends_halves(n), do: 1 + ends_halves(div(n, 2))

  @spec ends_depth(tree()) :: non_neg_integer()
  def ends_depth(nil), do: 0
  def ends_depth({left, _, right}), do: 1 + max(ends_depth(left), ends_depth(right))

  @spec ends_text(binary()) :: non_neg_integer()
  def ends_text(<<>>), do: 0
  def ends_text(<<_, rest::binary>>), do: 1 + ends_text(rest)

  # These lean on others, which have to end too.
  @spec ends_twice([integer()]) :: integer()
  def ends_twice(list), do: ends_sum(list) + ends_sum(ends_double(list))

  @spec ends_private([integer()]) :: integer()
  def ends_private(list), do: add(list, 0)

  @spec add([integer()], integer()) :: integer()
  defp add([], sum), do: sum
  defp add([first | rest], sum), do: add(rest, first + sum)

  # A number inside a value goes down.
  @spec ends_unpack([{atom(), pos_integer()}]) :: [atom()]
  def ends_unpack([]), do: []
  def ends_unpack([{item, 1} | rest]), do: [item | ends_unpack(rest)]
  def ends_unpack([{item, n} | rest]), do: [item | ends_unpack([{item, n - 1} | rest])]

  # -- These do not, or raise --------------------------------------------------------------------

  @spec trap_unpack([{atom(), pos_integer()}]) :: [atom()]
  def trap_unpack([]), do: []
  def trap_unpack([{item, n} | rest]), do: [item | trap_unpack([{item, n + 1} | rest])]

  # The number goes down, but it has no end: there is no lowest integer.
  @spec trap_state({integer(), [integer()]}) :: [integer()]
  def trap_state({0, done}), do: done
  def trap_state({n, done}), do: trap_state({n - 1, done})

  # The number goes down by as much as the list grows.
  @spec trap_moves({non_neg_integer(), [integer()]}) :: :done
  def trap_moves({0, list}), do: trap_moves({length(list), []})
  def trap_moves({n, list}), do: trap_moves({n - 1, [n | list]})

  @spec trap_same(integer()) :: integer()
  def trap_same(n), do: trap_same(n)

  @spec trap_grows(integer()) :: :done
  def trap_grows(n) when n != 0, do: trap_grows(n + 1)
  def trap_grows(_), do: :done

  # Ends only for numbers that are not negative.
  @spec trap_below_zero(integer()) :: :done
  def trap_below_zero(0), do: :done
  def trap_below_zero(n), do: trap_below_zero(n - 1)

  # Every other number steps over zero, and out of what the `@spec` allows.
  @spec trap_leaves_the_type(non_neg_integer()) :: :done
  def trap_leaves_the_type(0), do: :done
  def trap_leaves_the_type(-1), do: trap_leaves_the_type(-1)
  def trap_leaves_the_type(n), do: trap_leaves_the_type(n - 2)

  @spec trap_one_of_two(non_neg_integer()) :: non_neg_integer()
  def trap_one_of_two(0), do: 0
  def trap_one_of_two(n), do: trap_one_of_two(n - 1) + trap_one_of_two(n + 1)

  @spec trap_other_argument(integer(), integer()) :: :done
  def trap_other_argument(n, m) when n > 0, do: trap_other_argument(n, m - 1)
  def trap_other_argument(_, _), do: :done

  # Each of the two leans on the other. Neither ends.
  @spec trap_ping(integer()) :: integer()
  def trap_ping(n), do: trap_pong(n)

  @spec trap_pong(integer()) :: integer()
  def trap_pong(n), do: trap_ping(n)

  @spec trap_calls_a_loop(integer()) :: integer()
  def trap_calls_a_loop(n), do: 1 + forever(n)

  @spec forever(integer()) :: integer()
  defp forever(n), do: forever(n + 1)

  # Goes down by half and up by one: 2, 1, 2, 1.
  @spec trap_up_and_down(pos_integer()) :: :done
  def trap_up_and_down(n) when n > 1, do: trap_up_and_down(div(n, 2))
  def trap_up_and_down(n), do: trap_up_and_down(n + 1)

  @spec trap_keeps_the_list([integer()]) :: integer()
  def trap_keeps_the_list([]), do: 0
  def trap_keeps_the_list([first | _] = list), do: first + trap_keeps_the_list(list)

  @spec trap_swaps(integer(), integer()) :: :done
  def trap_swaps(a, b) when a > 0, do: trap_swaps(b, a)
  def trap_swaps(_, _), do: :done

  # The result is not used, but it is waited for.
  @spec trap_not_used(integer()) :: :done
  def trap_not_used(n) do
    _ = forever(n)
    :done
  end

  # What is rescued here never comes.
  @spec trap_rescued(integer()) :: integer()
  def trap_rescued(n) do
    trap_rescued(n)
  rescue
    _ -> 0
  end

  # Nor is anything caught here. A handler for all failures does not end a loop.
  @spec trap_caught(integer()) :: integer()
  def trap_caught(n) do
    trap_caught(n)
  catch
    _, _ -> 0
  end

  @spec trap_caught_elsewhere(integer()) :: integer()
  def trap_caught_elsewhere(n) do
    forever(n)
  catch
    _, _ -> 0
  end

  @spec trap_caught_within(integer()) :: integer()
  def trap_caught_within(n) do
    try do
      forever(n)
    after
      :done
    end
  catch
    _, _ -> 0
  end

  @spec ends_caught([integer()]) :: integer()
  def ends_caught(numbers) do
    div(1, ends_caught_sum(numbers))
  catch
    _, _ -> 0
  end

  @spec ends_caught_sum([integer()]) :: integer()
  def ends_caught_sum([]), do: 0
  def ends_caught_sum([first | rest]), do: first + ends_caught_sum(rest)

  @spec trap_raises_at_the_end([integer()]) :: integer()
  def trap_raises_at_the_end([last]), do: div(1, last)
  def trap_raises_at_the_end([_ | rest]), do: trap_raises_at_the_end(rest)

  # -- Out of reach for now ----------------------------------------------------------------------

  # Only the number counts, and it is one of several things in a value.
  @spec later_state({non_neg_integer(), [integer()]}) :: [integer()]
  def later_state({0, done}), do: done
  def later_state({n, done}), do: later_state({n - 1, [n | done]})

  @spec later_two_measures(non_neg_integer(), non_neg_integer()) :: non_neg_integer()
  def later_two_measures(0, n), do: n + 1
  def later_two_measures(m, 0), do: later_two_measures(m - 1, 1)
  def later_two_measures(m, n), do: later_two_measures(m - 1, later_two_measures(m, n - 1))
end
