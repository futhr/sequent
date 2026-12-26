defmodule Sequent.Test.Walks do
  @moduledoc """
  Ordinary functions on lists. What the `@spec` of a `true_` one says is true, and it never raises. A `raises_` one raises for some
  input, and a `wrong_` one returns something that its `@spec` excludes. No function here is run by the test that uses them.
  """

  @type user :: %{name: String.t(), age: non_neg_integer(), tags: [atom()]}
  @type item :: %{price: non_neg_integer(), count: pos_integer()}

  # -- What a filter lets through ----------------------------------------------------------------

  @spec true_filter([integer()]) :: [pos_integer()]
  def true_filter(list), do: Enum.filter(list, &(&1 > 0))

  @spec wrong_filter([integer()]) :: [pos_integer()]
  def wrong_filter(list), do: Enum.filter(list, &(&1 >= 0))

  @spec true_reject([integer()]) :: [pos_integer()]
  def true_reject(list), do: Enum.reject(list, &(&1 <= 0))

  @spec wrong_reject([integer()]) :: [pos_integer()]
  def wrong_reject(list), do: Enum.reject(list, &(&1 > 0))

  @spec true_take_while([integer()]) :: [pos_integer()]
  def true_take_while(list), do: Enum.take_while(list, &(&1 > 0))

  # What comes after the first one that fails can be anything.
  @spec wrong_drop_while([integer()]) :: [pos_integer()]
  def wrong_drop_while(list), do: Enum.drop_while(list, &(&1 <= 0))

  @spec true_two([integer()]) :: [1..9]
  def true_two(list), do: list |> Enum.filter(&(&1 > 0)) |> Enum.sort() |> Enum.reject(&(&1 > 9))

  @spec wrong_two([integer()]) :: [1..9]
  def wrong_two(list),
    do: list |> Enum.filter(&(&1 > 0)) |> Enum.sort() |> Enum.reject(&(&1 > 10))

  @spec true_chain([integer()]) :: [pos_integer()]
  def true_chain(list),
    do:
      list
      |> Enum.map(&(&1 + 1))
      |> Enum.filter(&(&1 > 0))
      |> Enum.sort()
      |> Enum.uniq()
      |> Enum.take(3)

  # The filter comes first, and what `map` does afterwards is not filtered.
  @spec wrong_chain([integer()]) :: [pos_integer()]
  def wrong_chain(list), do: list |> Enum.filter(&(&1 > 0)) |> Enum.map(&(&1 - 1))

  @spec true_divide([integer()]) :: [integer()]
  def true_divide(list), do: list |> Enum.filter(&(&1 != 0)) |> Enum.map(&div(100, &1))

  @spec raises_divide([integer()]) :: [integer()]
  def raises_divide(list), do: list |> Enum.reject(&(&1 != 0)) |> Enum.map(&div(100, &1))

  @spec true_for([integer()]) :: [pos_integer()]
  def true_for(list), do: for(n <- list, n > 0, do: n)

  @spec wrong_for([integer()]) :: [pos_integer()]
  def wrong_for(list), do: for(n <- list, n > -1, do: n)

  @spec true_first([integer()]) :: pos_integer() | nil
  def true_first(list), do: list |> Enum.filter(&(&1 > 0)) |> List.first()

  @spec true_match([integer()]) :: pos_integer()
  def true_match(list) do
    case Enum.filter(list, &(&1 > 0)) do
      [] -> 1
      [_] -> 2
      [_, second | _] -> second
    end
  end

  @spec true_split([integer()]) :: {[pos_integer()], [integer()]}
  def true_split(list), do: Enum.split_with(list, &(&1 > 0))

  @spec wrong_split([integer()]) :: {[integer()], [pos_integer()]}
  def wrong_split(list), do: Enum.split_with(list, &(&1 > 0))

  # -- One of the elements -----------------------------------------------------------------------

  @spec true_max([integer()]) :: integer()
  def true_max(list), do: if(list == [], do: 0, else: Enum.max(list))

  @spec true_max_positive([integer()]) :: pos_integer() | nil
  def true_max_positive(list) do
    case Enum.filter(list, &(&1 > 0)) do
      [] -> nil
      positive -> Enum.max(positive)
    end
  end

  @spec raises_max([integer()]) :: integer()
  def raises_max(list), do: Enum.max(list)

  @spec raises_min_of_kept([integer(), ...]) :: integer()
  def raises_min_of_kept(list), do: list |> Enum.filter(&(&1 > 0)) |> Enum.min()

  @spec true_max_by([user(), ...]) :: String.t()
  def true_max_by(users), do: Enum.max_by(users, & &1.age).name

  # This name of an order is one for `Enum.sort/2` only.
  @spec raises_max_order([integer(), ...]) :: integer()
  def raises_max_order(list), do: Enum.max(list, :asc)

  @spec raises_max_by([user(), ...]) :: integer()
  def raises_max_by(users), do: Enum.max_by(users, & &1.birthday).age

  @spec true_at([integer()], integer()) :: integer() | nil
  def true_at(list, at), do: Enum.at(list, at)

  @spec wrong_at([integer()], integer()) :: integer()
  def wrong_at(list, at), do: Enum.at(list, at)

  @spec true_last([integer()]) :: integer()
  def true_last(list), do: List.last(list) || 0

  @spec true_find([user()], String.t()) :: {:ok, user()} | :error
  def true_find(users, name) do
    case Enum.find(users, &(&1.name == name)) do
      nil -> :error
      user -> {:ok, user}
    end
  end

  @spec true_found([integer()]) :: integer()
  def true_found(list), do: div(100, Enum.find(list, 1, &(&1 > 0)))

  @spec raises_found([integer()]) :: integer()
  def raises_found(list), do: div(100, Enum.find(list, 0, &(&1 > 0)))

  # -- Made from the elements --------------------------------------------------------------------

  @spec true_names([user()]) :: [String.t()]
  def true_names(users),
    do: users |> Enum.filter(&(&1.age >= 18)) |> Enum.map(& &1.name) |> Enum.sort()

  @spec true_join([user()]) :: String.t()
  def true_join(users), do: Enum.map_join(users, ", ", & &1.name)

  @spec raises_join([user()]) :: String.t()
  def raises_join(users), do: Enum.map_join(users, ", ", & &1)

  @spec raises_joiner([user()], term()) :: String.t()
  def raises_joiner(users, joiner), do: Enum.map_join(users, joiner, & &1.name)

  @spec true_tags([user()]) :: [atom()]
  def true_tags(users), do: users |> Enum.flat_map(& &1.tags) |> Enum.uniq()

  @spec raises_tags([user()]) :: [atom()]
  def raises_tags(users), do: Enum.flat_map(users, & &1.age)

  @spec true_index([String.t()]) :: [{String.t(), pos_integer()}]
  def true_index(list), do: Enum.with_index(list, 1)

  @spec wrong_index([String.t()]) :: [{String.t(), pos_integer()}]
  def wrong_index(list), do: Enum.with_index(list)

  @spec true_zip([integer()], [String.t()]) :: [{integer(), String.t()}]
  def true_zip(first, second), do: Enum.zip(first, second)

  @spec wrong_zip([integer()], [String.t()]) :: [{String.t(), integer()}]
  def wrong_zip(first, second), do: Enum.zip(first, second)

  @spec true_concat([[integer()]]) :: [integer()]
  def true_concat(lists), do: Enum.concat(lists)

  @spec wrong_concat([integer()], [atom()]) :: [integer()]
  def wrong_concat(first, second), do: first ++ second

  @spec true_sum([item()]) :: integer()
  def true_sum(items), do: items |> Enum.map(&(&1.price * &1.count)) |> Enum.sum()

  @spec raises_sum([user()]) :: integer()
  def raises_sum(users), do: users |> Enum.map(& &1.name) |> Enum.sum()

  @spec true_sort([user()]) :: [user()]
  def true_sort(users), do: Enum.sort_by(users, & &1.age, :desc)

  @spec raises_sort([user()]) :: [user()]
  def raises_sort(users), do: Enum.sort(users, &(&1.age + &2.name > 0))

  # -- From step to step -------------------------------------------------------------------------

  @spec true_total([item()]) :: non_neg_integer()
  def true_total(items),
    do: Enum.reduce(items, 0, fn item, sum -> sum + item.price * item.count end)

  @spec wrong_total([%{price: integer()}]) :: non_neg_integer()
  def wrong_total(items), do: Enum.reduce(items, 0, fn item, sum -> sum + item.price end)

  # Each step keeps the type, but the start value does not have it.
  @spec wrong_start([item()]) :: non_neg_integer()
  def wrong_start(items), do: Enum.reduce(items, -1, fn item, sum -> sum + item.price end)

  @spec true_reverse([integer()]) :: [integer()]
  def true_reverse(list), do: Enum.reduce(list, [], &[&1 | &2])

  @spec true_range([integer(), ...]) :: {integer(), integer()}
  def true_range([first | rest]),
    do: Enum.reduce(rest, {first, first}, fn n, {low, high} -> {min(n, low), max(n, high)} end)

  # Zero is an integer as well, and the next step divides by it.
  @spec raises_quotient([integer()]) :: integer()
  def raises_quotient(list), do: Enum.reduce(list, 1, fn n, all -> div(n, all) end)

  @spec true_quotient([pos_integer()]) :: pos_integer()
  def true_quotient(list), do: Enum.reduce(list, 1, fn n, all -> div(100 + n, all) + n end)

  @spec true_until([integer()], integer()) :: integer()
  def true_until(list, limit) do
    Enum.reduce_while(list, 0, fn n, sum ->
      if sum + n > limit, do: {:halt, sum}, else: {:cont, sum + n}
    end)
  end

  @spec raises_until([integer()], integer()) :: integer()
  def raises_until(list, limit) do
    Enum.reduce_while(list, 0, fn n, sum ->
      if sum + n > limit, do: sum, else: {:cont, sum + n}
    end)
  end

  @spec true_first_value([integer(), ...]) :: integer()
  def true_first_value(list), do: Enum.reduce(list, &(&1 + &2))

  @spec raises_first_value([integer()]) :: integer()
  def raises_first_value(list), do: Enum.reduce(list, &(&1 + &2))

  # The first element is no element of the result, but the start value.
  @spec raises_first_kind([integer() | String.t(), ...]) :: integer()
  def raises_first_kind(list),
    do: Enum.reduce(list, fn n, sum -> if(is_integer(n), do: n, else: 0) + sum end)

  @spec true_running([integer()]) :: integer()
  def true_running(list), do: list |> Enum.map_reduce(0, &{&1 + &2, &1 + &2}) |> elem(1)

  @spec true_counted([atom()]) :: map()
  def true_counted(list), do: Enum.reduce(list, %{}, &Map.put(&2, &1, true))

  @spec true_folded([integer()]) :: integer()
  def true_folded(list), do: List.foldr(list, 0, &(&1 - &2))

  @spec true_squares([integer()]) :: non_neg_integer()
  def true_squares(list), do: list |> Enum.map(&(&1 * &1)) |> Enum.sum()

  @spec wrong_squares([integer()]) :: pos_integer()
  def wrong_squares(list), do: list |> Enum.map(&(&1 * &1)) |> Enum.sum()

  @spec wrong_cubes([integer()]) :: non_neg_integer()
  def wrong_cubes(list), do: list |> Enum.map(&(&1 * &1 * &1)) |> Enum.sum()

  @spec true_sum_by([item()]) :: non_neg_integer()
  def true_sum_by(items), do: Enum.sum_by(items, &(&1.price * &1.count))

  @spec true_product([pos_integer()]) :: pos_integer()
  def true_product(list), do: Enum.product(list)

  @spec wrong_product([non_neg_integer()]) :: pos_integer()
  def wrong_product(list), do: Enum.product(list)

  @spec true_for_sum([item()], integer()) :: non_neg_integer()
  def true_for_sum(items, limit) do
    for %{price: price} when price > limit <- items, price != 3, reduce: 0 do
      sum -> sum + price
    end
  end

  @spec wrong_for_sum([item()]) :: non_neg_integer()
  def wrong_for_sum(items) do
    for %{price: price} <- items, reduce: 0 do
      sum -> price - sum
    end
  end

  # No clause fits what the first step makes of the start value.
  @spec raises_for_clause([item()]) :: 0 | 1
  def raises_for_clause(items) do
    for _ <- items, reduce: 0 do
      0 -> 1
    end
  end

  @spec true_for_two([integer()], [integer()]) :: [integer()]
  def true_for_two(first, second) do
    for a <- first, b <- second, a != b, reduce: [] do
      list -> [a - b | list]
    end
  end

  @spec true_pages([integer()], pos_integer()) :: [[integer()]]
  def true_pages(list, size), do: Enum.chunk_every(list, size)

  @spec raises_pages([integer()], integer()) :: [[integer()]]
  def raises_pages(list, size), do: Enum.chunk_every(list, size)

  @spec raises_sum_by([integer()]) :: integer()
  def raises_sum_by(list), do: Enum.sum_by(list, &div(12, &1))

  @spec raises_product_by([integer()]) :: integer()
  def raises_product_by(list), do: Enum.product_by(list, &div(12, &1))

  # -- What to do with an empty list ---------------------------------------------------------------

  @spec true_top([non_neg_integer()]) :: non_neg_integer()
  def true_top(list), do: Enum.max(list, fn -> 0 end)

  @spec wrong_top([integer()]) :: non_neg_integer()
  def wrong_top(list), do: Enum.max(list, fn -> 0 end)

  @spec wrong_top_of_none([pos_integer()]) :: pos_integer()
  def wrong_top_of_none(list), do: Enum.max(list, fn -> 0 end)

  @spec true_lowest([non_neg_integer()]) :: non_neg_integer() | nil
  def true_lowest(list), do: Enum.min(list, fn -> nil end)

  @spec raises_lowest([non_neg_integer()]) :: non_neg_integer()
  def raises_lowest(list), do: Enum.min(list, &<=/2)

  @spec true_dearest([item()]) :: item() | nil
  def true_dearest(items), do: Enum.max_by(items, & &1.price, fn -> nil end)

  @spec raises_dearest([item()]) :: item() | nil
  def raises_dearest(items), do: Enum.max_by(items, &div(&1.price, &1.price), fn -> nil end)

  @spec true_cheapest([item()]) :: item() | nil
  def true_cheapest(items), do: Enum.min_by(items, & &1.price, fn -> nil end)

  # Nothing is left of the list, and still a function that takes the wrong number of arguments is not accepted.
  @spec raises_map_nothing([integer()]) :: [integer()]
  def raises_map_nothing(list), do: list |> nothing() |> Enum.map(fn -> 1 end)

  @spec raises_reduce_nothing([integer()]) :: integer()
  def raises_reduce_nothing(list), do: list |> nothing() |> Enum.reduce(0, fn _ -> 1 end)

  @spec true_map_nothing([integer()]) :: [integer()]
  def true_map_nothing(list), do: list |> nothing() |> Enum.map(&div(1, &1 - &1))

  defp nothing(list), do: list |> Enum.filter(&(&1 > 0)) |> Enum.sort() |> Enum.reject(&(&1 > 0))
end
