defmodule Sequent.Models do
  # A function here has the `@spec` of the one that it stands for.
  # credo:disable-for-this-file Credo.Check.Readability.Specs
  # What counts here is that a proof can use it. Nobody runs it outside of tests.
  # credo:disable-for-this-file Credo.Check.Refactor.AppendSingleItem

  @moduledoc """
  Expands one step of a standard library list operation for induction.

  A proof by induction needs to know how `Enum.sum/1` of a list follows from `Enum.sum/1` of its tail. That is written
  here, as ordinary Elixir. A model takes one step and leaves the rest to the real function:

      def map([first | rest], function), do: [function.(first) | Enum.map(rest, function)]

  Where a model has nothing to say, it calls the real function with the same arguments. So for every input that there is,
  a model must do what the real function does. A test runs both and compares them, also on improper lists, on maps, and on
  lists with floats.
  """

  @models %{
    {Enum, :all?, 2} => :all?,
    {Enum, :any?, 2} => :any?,
    {Enum, :at, 2} => :at,
    {Enum, :concat, 1} => :concat,
    {Enum, :concat, 2} => :concat,
    {Enum, :count, 1} => :count,
    {Enum, :count, 2} => :count,
    {Enum, :drop, 2} => :drop,
    {Enum, :drop_while, 2} => :drop_while,
    {Enum, :empty?, 1} => :empty?,
    {Enum, :filter, 2} => :filter,
    {Enum, :find, 2} => :find,
    {Enum, :find, 3} => :find,
    {Enum, :find_index, 2} => :find_index,
    {Enum, :find_value, 2} => :find_value,
    {Enum, :find_value, 3} => :find_value,
    {Enum, :flat_map, 2} => :flat_map,
    {Enum, :map, 2} => :map,
    {Enum, :member?, 2} => :member?,
    {Enum, :reduce, 2} => :reduce,
    {Enum, :reduce, 3} => :reduce,
    {Enum, :reject, 2} => :reject,
    {Enum, :reverse, 1} => :reverse,
    {Enum, :reverse, 2} => :reverse,
    {Enum, :split, 2} => :split,
    {Enum, :split_with, 2} => :split_with,
    {Enum, :sum, 1} => :sum,
    {Enum, :take, 2} => :take,
    {Enum, :take_while, 2} => :take_while,
    {Enum, :to_list, 1} => :to_list,
    {Enum, :zip, 2} => :zip,
    {List, :foldl, 3} => :foldl,
    {List, :foldr, 3} => :foldr,
    {:erlang, :++, 2} => :append,
    {:erlang, :--, 2} => :subtract,
    {:erlang, :length, 1} => :length,
    {:lists, :delete, 2} => :delete,
    {:lists, :filter, 2} => :erlang_filter,
    {:lists, :foldl, 3} => :erlang_foldl,
    {:lists, :foldr, 3} => :erlang_foldr,
    {:lists, :map, 2} => :erlang_map,
    {:lists, :member, 2} => :erlang_member,
    {:lists, :reverse, 1} => :erlang_reverse,
    {:lists, :reverse, 2} => :erlang_reverse
  }

  @doc "The function here that says one step of a library function."
  @spec for(mfa()) :: {module(), atom(), arity()} | nil
  def for({_, _, arity} = function) do
    with name when name != nil <- @models[function], do: {__MODULE__, name, arity}
  end

  @doc "All models, for tests."
  @spec all() :: %{mfa() => atom()}
  def all, do: @models

  # -- Enum --------------------------------------------------------------------------------------

  @doc false
  def all?([], test) when is_function(test, 1), do: true

  def all?([first | rest], test) when is_list(rest),
    do: if(test.(first), do: Enum.all?(rest, test), else: false)

  def all?(other, test), do: Enum.all?(other, test)

  @doc false
  def any?([], test) when is_function(test, 1), do: false

  def any?([first | rest], test) when is_list(rest),
    do: if(test.(first), do: true, else: Enum.any?(rest, test))

  def any?(other, test), do: Enum.any?(other, test)

  @doc false
  def at([], index) when is_integer(index), do: nil
  def at([first | _], 0), do: first

  def at([_ | rest], index) when is_list(rest) and is_integer(index) and index > 0,
    do: Enum.at(rest, index - 1)

  def at(other, index), do: Enum.at(other, index)

  @doc false
  def concat([]), do: []
  def concat([first | rest]) when is_list(rest) and is_list(first), do: first ++ Enum.concat(rest)
  def concat(other), do: Enum.concat(other)

  @doc false
  def concat(left, right) when is_list(left) and is_list(right), do: left ++ right
  def concat(left, right), do: Enum.concat(left, right)

  @doc false
  def count([]), do: 0
  def count([_ | rest]) when is_list(rest), do: 1 + Enum.count(rest)
  def count(other), do: Enum.count(other)

  @doc false
  def count([], test) when is_function(test, 1), do: 0

  def count([first | rest], test) when is_list(rest) do
    if test.(first), do: 1 + Enum.count(rest, test), else: Enum.count(rest, test)
  end

  def count(other, test), do: Enum.count(other, test)

  @doc false
  def drop(list, 0) when is_list(list), do: list
  def drop([], amount) when is_integer(amount), do: []

  def drop([_ | rest], amount) when is_list(rest) and is_integer(amount) and amount > 0,
    do: Enum.drop(rest, amount - 1)

  def drop(other, amount), do: Enum.drop(other, amount)

  @doc false
  def drop_while([], test) when is_function(test, 1), do: []

  def drop_while([first | rest] = list, test) when is_list(rest),
    do: if(test.(first), do: Enum.drop_while(rest, test), else: list)

  def drop_while(other, test), do: Enum.drop_while(other, test)

  @doc false
  def empty?([]), do: true
  def empty?([_ | _]), do: false
  def empty?(other), do: Enum.empty?(other)

  @doc false
  def filter([], test) when is_function(test, 1), do: []

  def filter([first | rest], test) when is_list(rest) do
    if test.(first), do: [first | Enum.filter(rest, test)], else: Enum.filter(rest, test)
  end

  def filter(other, test), do: Enum.filter(other, test)

  @doc false
  def find([], test) when is_function(test, 1), do: nil

  def find([first | rest], test) when is_list(rest),
    do: if(test.(first), do: first, else: Enum.find(rest, test))

  def find(other, test), do: Enum.find(other, test)

  @doc false
  def find([], default, test) when is_function(test, 1), do: default

  def find([first | rest], default, test) when is_list(rest),
    do: if(test.(first), do: first, else: Enum.find(rest, default, test))

  def find(other, default, test), do: Enum.find(other, default, test)

  @doc false
  def find_index([], test) when is_function(test, 1), do: nil

  def find_index([first | rest], test) when is_list(rest) do
    if test.(first) do
      0
    else
      index = Enum.find_index(rest, test)
      if index, do: index + 1
    end
  end

  def find_index(other, test), do: Enum.find_index(other, test)

  @doc false
  def find_value([], function) when is_function(function, 1), do: nil

  def find_value([first | rest], function) when is_list(rest),
    do: function.(first) || Enum.find_value(rest, function)

  def find_value(other, function), do: Enum.find_value(other, function)

  @doc false
  def find_value([], default, function) when is_function(function, 1), do: default

  def find_value([first | rest], default, function) when is_list(rest),
    do: function.(first) || Enum.find_value(rest, default, function)

  def find_value(other, default, function), do: Enum.find_value(other, default, function)

  @doc false
  def flat_map([], function) when is_function(function, 1), do: []

  def flat_map([first | rest] = list, function) when is_list(rest) do
    case function.(first) do
      made when is_list(made) -> made ++ Enum.flat_map(rest, function)
      _ -> Enum.flat_map(list, function)
    end
  end

  def flat_map(other, function), do: Enum.flat_map(other, function)

  @doc false
  def map([], function) when is_function(function, 1), do: []

  def map([first | rest], function) when is_list(rest),
    do: [function.(first) | Enum.map(rest, function)]

  def map(other, function), do: Enum.map(other, function)

  @doc false
  def member?([], _), do: false

  def member?([first | rest], value) when is_list(rest),
    do: first === value or Enum.member?(rest, value)

  def member?(other, value), do: Enum.member?(other, value)

  @doc false
  def reduce([first | rest], function) when is_list(rest) and is_function(function, 2),
    do: Enum.reduce(rest, first, function)

  def reduce(other, function), do: Enum.reduce(other, function)

  @doc false
  def reduce([], total, function) when is_function(function, 2), do: total

  def reduce([first | rest], total, function) when is_list(rest),
    do: Enum.reduce(rest, function.(first, total), function)

  def reduce(other, total, function), do: Enum.reduce(other, total, function)

  @doc false
  def reject([], test) when is_function(test, 1), do: []

  def reject([first | rest], test) when is_list(rest) do
    if test.(first), do: Enum.reject(rest, test), else: [first | Enum.reject(rest, test)]
  end

  def reject(other, test), do: Enum.reject(other, test)

  @doc false
  def reverse([]), do: []
  def reverse([first | rest]) when is_list(rest), do: Enum.reverse(rest) ++ [first]
  def reverse(other), do: Enum.reverse(other)

  @doc false
  def reverse([], tail) when is_list(tail), do: tail

  def reverse([first | rest], tail) when is_list(rest) and is_list(tail),
    do: Enum.reverse(rest, [first | tail])

  def reverse(other, tail), do: Enum.reverse(other, tail)

  @doc false
  def split(list, amount) when is_list(list) and is_integer(amount) and amount >= 0,
    do: {Enum.take(list, amount), Enum.drop(list, amount)}

  def split(other, amount), do: Enum.split(other, amount)

  # Adding floats in another order gives another result, so this is said for integers only.
  @doc false
  def split_with([], test) when is_function(test, 1), do: {[], []}

  def split_with([first | rest], test) when is_list(rest) do
    yes? = test.(first)
    {yes, no} = Enum.split_with(rest, test)
    if yes?, do: {[first | yes], no}, else: {yes, [first | no]}
  end

  def split_with(other, test), do: Enum.split_with(other, test)

  @doc false
  def sum([]), do: 0

  def sum([first | rest] = list) when is_list(rest) do
    case Enum.sum(rest) do
      total when is_integer(first) and is_integer(total) -> first + total
      _ -> Enum.sum(list)
    end
  end

  def sum(other), do: Enum.sum(other)

  @doc false
  def take(list, 0) when is_list(list), do: []
  def take([], amount) when is_integer(amount), do: []

  def take([first | rest], amount) when is_list(rest) and is_integer(amount) and amount > 0,
    do: [first | Enum.take(rest, amount - 1)]

  def take(other, amount), do: Enum.take(other, amount)

  @doc false
  def take_while([], test) when is_function(test, 1), do: []

  def take_while([first | rest], test) when is_list(rest),
    do: if(test.(first), do: [first | Enum.take_while(rest, test)], else: [])

  def take_while(other, test), do: Enum.take_while(other, test)

  @doc false
  def to_list(list) when is_list(list), do: list
  def to_list(other), do: Enum.to_list(other)

  @doc false
  def zip([], list) when is_list(list), do: []
  def zip([_ | _], []), do: []

  def zip([a | left], [b | right]) when is_list(left) and is_list(right),
    do: [{a, b} | Enum.zip(left, right)]

  def zip(left, right), do: Enum.zip(left, right)

  # -- List and :lists ---------------------------------------------------------------------------

  @doc false
  def foldl(list, total, function), do: :lists.foldl(function, total, list)
  @doc false
  def foldr(list, total, function), do: :lists.foldr(function, total, list)

  # On the left of `++` there must be a list, so a clause that is missing here is a raise there.
  @doc false
  def append([], right), do: right
  def append([first | rest], right), do: [first | rest ++ right]

  @doc false
  def length([]), do: 0
  def length([_ | rest]), do: 1 + Kernel.length(rest)

  @doc false
  def subtract([], []), do: []
  def subtract([first | rest], []), do: [first | rest -- []]
  def subtract(left, [first | rest]) when is_list(left), do: :lists.delete(first, left) -- rest
  def subtract(left, right), do: left -- right

  @doc false
  def delete(_, []), do: []

  def delete(value, [first | rest]),
    do: if(first === value, do: rest, else: [first | :lists.delete(value, rest)])

  def delete(value, other), do: :lists.delete(value, other)

  @doc false
  def erlang_foldl(function, total, []) when is_function(function, 2), do: total

  def erlang_foldl(function, total, [first | rest]),
    do: :lists.foldl(function, function.(first, total), rest)

  def erlang_foldl(function, total, other), do: :lists.foldl(function, total, other)

  @doc false
  def erlang_foldr(function, total, []) when is_function(function, 2), do: total

  def erlang_foldr(function, total, [first | rest]),
    do: function.(first, :lists.foldr(function, total, rest))

  def erlang_foldr(function, total, other), do: :lists.foldr(function, total, other)

  @doc false
  def erlang_filter(test, []) when is_function(test, 1), do: []

  def erlang_filter(test, [first | rest]) when is_function(test, 1) and is_list(rest) do
    case test.(first) do
      true -> [first | :lists.filter(test, rest)]
      false -> :lists.filter(test, rest)
    end
  end

  def erlang_filter(test, other), do: :lists.filter(test, other)

  @doc false
  def erlang_map(function, []) when is_function(function, 1), do: []
  def erlang_map(function, [first | rest]), do: [function.(first) | :lists.map(function, rest)]
  def erlang_map(function, other), do: :lists.map(function, other)

  @doc false
  def erlang_member(_, []), do: false
  def erlang_member(value, [first | rest]), do: first === value or :lists.member(value, rest)

  @doc false
  def erlang_reverse([]), do: []
  def erlang_reverse([first | rest]), do: :lists.reverse(rest) ++ [first]
  def erlang_reverse(other), do: :lists.reverse(other)

  @doc false
  def erlang_reverse([], tail), do: tail
  def erlang_reverse([first | rest], tail), do: :lists.reverse(rest, [first | tail])
  def erlang_reverse(other, tail), do: :lists.reverse(other, tail)
end
