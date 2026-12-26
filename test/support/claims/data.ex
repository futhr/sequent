defmodule Sequent.Test.Claims.Data do
  @moduledoc """
  Everyday data: ranges, pages, limits, settings, input from outside, carts.

  Each `true_` law has a `false_` twin, which is the same claim with a mistake that people make.
  """

  use Sequent, check: :contracts

  # -- Ranges and pages --------------------------------------------------------------------------

  @spec clamp(integer(), integer(), integer()) :: integer()
  def clamp(n, low, high), do: n |> max(low) |> min(high)

  law true_clamp_stays_inside(n :: integer(), low :: integer(), high :: integer()),
    requires: low <= high do
    low <= clamp(n, low, high) and clamp(n, low, high) <= high
  end

  law false_clamp_stays_inside(n :: integer(), low :: integer(), high :: integer()) do
    low <= clamp(n, low, high) and clamp(n, low, high) <= high
  end

  @spec overlap?({integer(), integer()}, {integer(), integer()}) :: boolean()
  def overlap?({a, b}, {c, d}), do: a < d and c < b

  law true_overlap_has_a_common_point(
        a :: integer(),
        b :: integer(),
        c :: integer(),
        d :: integer(),
        n :: integer()
      ) do
    implies(a <= n and n < b and c <= n and n < d, overlap?({a, b}, {c, d}))
  end

  law false_overlap_has_a_common_point(
        a :: integer(),
        b :: integer(),
        c :: integer(),
        d :: integer(),
        n :: integer()
      ) do
    implies(a <= n and n <= b and c <= n and n <= d, overlap?({a, b}, {c, d}))
  end

  law true_overlap_goes_both_ways(a :: {integer(), integer()}, b :: {integer(), integer()}) do
    overlap?(a, b) == overlap?(b, a)
  end

  law false_overlap_with_itself(a :: {integer(), integer()}), do: overlap?(a, a)

  @spec pages(non_neg_integer(), pos_integer()) :: non_neg_integer()
  def pages(total, size), do: div(total + size - 1, size)

  law true_every_row_has_a_page(total :: non_neg_integer()), do: pages(total, 20) * 20 >= total
  law false_last_page_is_full(total :: non_neg_integer()), do: pages(total, 20) * 20 == total
  law true_no_empty_page(total :: pos_integer()), do: (pages(total, 20) - 1) * 20 < total

  law false_no_full_page_at_the_end(total :: pos_integer()), do: pages(total, 20) * 20 > total

  # -- A limit on requests -----------------------------------------------------------------------

  @type bucket :: %{left: non_neg_integer(), size: pos_integer()}

  @spec take(bucket(), pos_integer()) :: {:ok, bucket()} | {:error, bucket()}
  def take(%{left: left} = bucket, cost) when left >= cost,
    do: {:ok, %{bucket | left: left - cost}}

  def take(bucket, _), do: {:error, bucket}

  @spec spend(bucket(), [pos_integer()]) :: {bucket(), non_neg_integer()}
  def spend(bucket, []), do: {bucket, 0}

  def spend(bucket, [cost | rest]) do
    case take(bucket, cost) do
      {:ok, bucket} ->
        {last, spent} = spend(bucket, rest)
        {last, spent + cost}

      {:error, bucket} ->
        spend(bucket, rest)
    end
  end

  law true_never_more_than_there_is(bucket :: bucket(), costs :: [pos_integer()]) do
    {_, spent} = spend(bucket, costs)
    spent <= bucket.left
  end

  law false_all_is_spent(bucket :: bucket(), costs :: [pos_integer()]) do
    {_, spent} = spend(bucket, costs)
    spent == Enum.sum(costs)
  end

  law true_spent_and_left_add_up(bucket :: bucket(), costs :: [pos_integer()]) do
    {last, spent} = spend(bucket, costs)
    last.left + spent == bucket.left
  end

  law false_something_is_left(bucket :: bucket(), costs :: [pos_integer()]) do
    {last, _} = spend(bucket, costs)
    last.left > 0
  end

  # -- Input from outside ------------------------------------------------------------------------

  @spec age(map()) :: {:ok, 0..150} | {:error, :missing | :invalid}
  def age(%{"age" => age}) when is_integer(age) and age in 0..150, do: {:ok, age}
  def age(%{"age" => _}), do: {:error, :invalid}
  def age(_), do: {:error, :missing}

  law true_input_is_checked(input :: map()) do
    case age(input) do
      {:ok, age} -> age >= 0 and age <= 150
      {:error, reason} -> reason in [:missing, :invalid]
    end
  end

  law false_input_is_missing(input :: map()),
    do: implies(age(input) != {:error, :invalid}, is_map_key(input, "age"))

  @spec settings(keyword()) :: %{limit: pos_integer(), order: :asc | :desc}
  def settings(options) do
    limit = Keyword.get(options, :limit)

    %{
      limit: if(is_integer(limit) and limit > 0, do: min(limit, 100), else: 20),
      order: if(options[:order] == :desc, do: :desc, else: :asc)
    }
  end

  law true_settings_have_limits(options :: keyword()), do: settings(options).limit in 1..100

  law false_settings_keep_the_limit(limit :: pos_integer()),
    do: settings(limit: limit).limit == limit

  # -- A cart ------------------------------------------------------------------------------------

  @type line :: %{sku: atom(), count: pos_integer()}

  @spec add([line()], atom()) :: [line()]
  def add([], sku), do: [%{sku: sku, count: 1}]
  def add([%{sku: sku} = line | rest], sku), do: [%{line | count: line.count + 1} | rest]
  def add([line | rest], sku), do: [line | add(rest, sku)]

  @spec items([line()]) :: non_neg_integer()
  def items([]), do: 0
  def items([line | rest]), do: line.count + items(rest)

  law true_one_more_item(cart :: [line()], sku :: atom()),
    do: items(add(cart, sku)) == items(cart) + 1

  law false_one_more_line(cart :: [line()], sku :: atom()),
    do: length(add(cart, sku)) == length(cart) + 1

  law true_order_of_adding(cart :: [line()], a :: atom(), b :: atom()) do
    items(add(add(cart, a), b)) == items(add(add(cart, b), a))
  end

  law false_order_of_adding(cart :: [line()], a :: atom(), b :: atom()) do
    add(add(cart, a), b) == add(add(cart, b), a)
  end

  @spec remove([line()], atom()) :: [line()]
  def remove(cart, sku), do: Enum.reject(cart, &(&1.sku == sku))

  law true_removed_is_gone(cart :: [line()], sku :: atom()) do
    not Enum.any?(remove(cart, sku), &(&1.sku == sku))
  end

  law false_removed_leaves_nothing(cart :: [line()], sku :: atom()), do: remove(cart, sku) == []

  law true_removing_twice(cart :: [line()], sku :: atom()) do
    remove(remove(cart, sku), sku) == remove(cart, sku)
  end

  law false_removing_before_adding(cart :: [line()], sku :: atom()) do
    remove(add(cart, sku), sku) == cart
  end
end
