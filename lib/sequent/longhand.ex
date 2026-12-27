defmodule Sequent.Longhand do
  # A function here has the `@spec` of the one that it stands for.
  # credo:disable-for-this-file Credo.Check.Readability.Specs
  # The long way is the point.
  # credo:disable-for-this-file Credo.Check.Refactor.FilterCount
  # credo:disable-for-this-file Credo.Check.Refactor.MapInto
  # credo:disable-for-this-file Credo.Check.Refactor.MapJoin

  @moduledoc """
  Expands shorthand calls to their standard library equivalents.

  `Enum.map_join(list, ",", fun)` is `list |> Enum.map(fun) |> Enum.join(",")`, and people change one into the other all the time. When two
  versions are compared, the short form is read as the long one. Then both versions make the same calls, and nothing has to be
  known about what these calls do. That works for anything that can be enumerated, and not only for lists.

  Each function here says it as ordinary Elixir. Where it has nothing to say, it calls the real function with the same arguments. So
  for every input that there is, it must do what the real function does, as long as the functions that it is given have no
  effects. A test runs both and compares them.
  """

  @forms %{
    {Enum, :at, 2} => :at,
    {Enum, :concat, 2} => :concat,
    {Enum, :count, 1} => :count,
    {Enum, :count, 2} => :count,
    {Enum, :empty?, 1} => :empty?,
    {Enum, :flat_map, 2} => :flat_map,
    {Enum, :into, 2} => :into,
    {Enum, :into, 3} => :into,
    {Enum, :map_join, 3} => :map_join,
    {Enum, :product, 1} => :product,
    {Enum, :product_by, 2} => :product_by,
    {Enum, :reject, 2} => :reject,
    {Enum, :reverse, 2} => :reverse,
    {Enum, :sum, 1} => :sum,
    {Enum, :sum_by, 2} => :sum_by,
    {Map, :new, 2} => :map_new,
    {MapSet, :new, 2} => :set_new
  }

  @doc """
  The function here that says what a short form stands for.

      iex> Sequent.Longhand.for({Enum, :map_join, 3})
      {Sequent.Longhand, :map_join, 3}
      iex> Sequent.Longhand.for({Enum, :map, 2})
      nil
  """
  @spec for(mfa()) :: {module(), atom(), arity()} | nil
  def for({_, _, arity} = function) do
    with name when name != nil <- @forms[function], do: {__MODULE__, name, arity}
  end

  @doc "All short forms, for tests."
  @spec all() :: %{mfa() => atom()}
  def all, do: @forms

  @doc false
  def at(list, 0) when is_list(list), do: List.first(list)
  def at(other, index), do: Enum.at(other, index)

  @doc false
  def concat(left, right) when is_list(left) and is_list(right), do: left ++ right
  def concat(left, right), do: Enum.concat(left, right)

  @doc false
  def count(list) when is_list(list), do: length(list)
  def count(other), do: Enum.count(other)

  @doc false
  def count(all, test) when is_function(test, 1), do: all |> Enum.filter(test) |> Enum.count()
  def count(all, test), do: Enum.count(all, test)

  @doc false
  def empty?(list) when is_list(list), do: list == []
  def empty?(other), do: Enum.empty?(other)

  @doc false
  def flat_map(all, function) when is_function(function, 1),
    do: all |> Enum.map(function) |> Enum.concat()

  def flat_map(all, function), do: Enum.flat_map(all, function)

  @doc false
  def into(all, map) when map == %{}, do: Map.new(all)
  def into(all, []), do: Enum.to_list(all)
  def into(all, other), do: Enum.into(all, other)

  @doc false
  def into(all, map, function) when map == %{} and is_function(function, 1),
    do: all |> Enum.map(function) |> Map.new()

  def into(all, [], function) when is_function(function, 1), do: Enum.map(all, function)
  def into(all, other, function), do: Enum.into(all, other, function)

  @doc false
  def map_join(all, joiner, function) when is_function(function, 1),
    do: all |> Enum.map(function) |> Enum.join(joiner)

  def map_join(all, joiner, function), do: Enum.map_join(all, joiner, function)

  @doc false
  def map_new(all, function) when is_function(function, 1),
    do: all |> Enum.map(function) |> Map.new()

  @doc false
  def product(all), do: Enum.reduce(all, 1, &*/2)

  @doc false
  def product_by(all, function) when is_function(function, 1),
    do: all |> Enum.map(function) |> Enum.product()

  @doc false
  def reject(all, test) when is_function(test, 1), do: Enum.filter(all, &(!test.(&1)))
  def reject(all, test), do: Enum.reject(all, test)

  @doc false
  def reverse(list, tail) when is_list(list) and is_list(tail), do: Enum.reverse(list) ++ tail
  def reverse(all, tail), do: Enum.reverse(all, tail)

  @doc false
  def set_new(all, function) when is_function(function, 1),
    do: all |> Enum.map(function) |> MapSet.new()

  @doc false
  def sum(all), do: Enum.reduce(all, 0, &+/2)

  @doc false
  def sum_by(all, function) when is_function(function, 1),
    do: all |> Enum.map(function) |> Enum.sum()
end
