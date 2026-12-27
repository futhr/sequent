defmodule Sequent.Test.Language do
  @moduledoc """
  One or more functions for each construct of the language. Every function takes one argument.

  The conformance test reads each of them with many arguments and compares with a real call.
  """

  import Sequent.Test.World

  defmodule Point do
    @moduledoc false
    defstruct x: 0, y: nil
  end

  @compile {:no_warn_undefined, Sequent.Test.Nowhere}

  # Numbers
  def add(x), do: x + 1
  def add_float(x), do: x + 1.5
  def multiply(x), do: x * x
  def subtract(x), do: 10 - x
  def negate(x), do: -x
  def divide(x), do: {div(x, 3), rem(x, 3)}
  def divide_by(x), do: {div(-17, x), rem(-17, x)}
  def slash(x), do: 1 / x
  def absolute(x), do: abs(x)
  def largest(x), do: {max(x, 1), min(x, 1), max(1, x), min(1.0, x)}
  def rounded(x), do: {round(x), trunc(x), floor(x), ceil(x)}

  # Comparing
  def ordered(x), do: {x < 1, x <= 1, x > 1, x >= 1}
  def equal(x), do: {x == 1, x === 1, x != 1.0, x !== 1.0}
  def equal_zero(x), do: {x == 0.0, x === 0.0, x == -0.0, x === -0.0}
  def equal_deep(x), do: {[x] == [1.0], {x} === {1}, %{a: x} == %{a: 1}, %{a: x} === %{a: 1.0}}

  # Booleans
  def both(x), do: x and ask(:right)
  def either(x), do: x or ask(:right)
  def loose_both(x), do: x && ask(:right)
  def loose_either(x), do: x || ask(:right)
  def inverse(x), do: {not (x == 1), !x}
  def strict_not(x), do: not x
  def exclusive(x), do: :erlang.xor(x, true)
  def strict_and(x), do: :erlang.and(x, true)

  # Type tests
  def tests(x) do
    {is_integer(x), is_float(x), is_number(x), is_atom(x), is_boolean(x), is_nil(x), is_binary(x),
     is_bitstring(x)}
  end

  def more_tests(x) do
    {is_list(x), is_tuple(x), is_map(x), is_function(x), is_function(x, 1), is_pid(x),
     is_struct(x)}
  end

  # Decisions
  def heads(0), do: :zero
  def heads(n) when is_integer(n) and n > 0, do: :positive
  def heads([]), do: :empty
  def heads([_]), do: :one
  def heads([a, a | _]), do: {:twice, a}
  def heads({:ok, value}), do: value
  def heads(%{name: name}), do: name
  def heads(%Point{x: x}), do: {:point, x}
  def heads("text"), do: :text

  def guard_order(x) when hd(x) == 1 when is_atom(x), do: :yes
  def guard_order(_), do: :no
  def guard_negated(x) when not (hd(x) == 1), do: :yes
  def guard_negated(_), do: :no

  def picks(x) do
    case x do
      {a, b} when a == b -> :pair
      {a, _} -> {:first, a}
      [h | t] -> {h, t}
      n when n in 1..3 -> :small
      n when n in [:a, :b] -> :letter
    end
  end

  def pinned(x) do
    one = 1

    case x do
      ^one -> :one
      {^one, y} -> y
      %{^one => y} -> {:key, y}
      _ -> :other
    end
  end

  def conditions(x) do
    cond do
      x == nil -> :nothing
      is_list(x) and length(x) > 1 -> :long
      y = is_map(x) && Map.get(x, :name) -> y
      x -> :something
    end
  end

  def conditions_open(x) do
    cond do
      is_atom(x) and x -> :atom
      is_integer(x) -> :integer
    end
  end

  def chain(x) do
    with {:ok, a} <- x,
         b = {a, 1},
         [c] when is_integer(c) <- [a] do
      {b, c}
    end
  end

  def chain_else(x) do
    with {:ok, a} <- x, true <- is_integer(a) do
      a
    else
      false -> :not_an_integer
      {:error, reason} -> reason
    end
  end

  # Values with parts
  def parts(x), do: {x, [x], [x | x], %{x => 1, 1 => x}}
  def written_twice(x), do: %{x => :first, 1 => :second}
  def update(x), do: %{x | name: 1}
  def update_effect(x), do: %{x | name: ask(:value)}
  def struct(x), do: %Point{y: x}
  def struct_field(x), do: %Point{x: 1, y: x}.y
  def struct_match(x), do: match?(%Point{}, x)
  def struct_name(%name{}), do: name
  def struct_name(_), do: nil
  def field(x), do: x.name
  def fields(x), do: {x[:name], x["name"]}
  def nested(x), do: x[:name][:first]
  def first_two([a, b | _]), do: {a, b}
  def last_of(x), do: List.last(x)
  def join_lists(x), do: x ++ [1]
  def prepend(x), do: [1, 2] ++ x
  def sizes(x), do: length(x)
  def map_sizes(x), do: map_size(x)
  def tuple_sizes(x), do: tuple_size(x)
  def heads_and_tails(x), do: {hd(x), tl(x)}
  def second(x), do: elem(x, 1)
  def replace_second(x), do: put_elem({1, 2, 3}, 1, x)

  # Maps
  def map_calls(x), do: {Map.get(x, :name), Map.fetch(x, :name), Map.has_key?(x, :name)}
  def map_changes(x), do: {Map.put(x, :name, 1), Map.delete(x, :name), Map.put_new(x, :name, 2)}
  def map_strict(x), do: Map.fetch!(x, :name)
  def map_merge(x), do: Map.merge(x, %{name: 1, other: 2})
  def map_take(x), do: {Map.take(x, [:name]), Map.drop(x, [:name])}
  def map_update(x), do: Map.update(x, :name, 0, &[&1])

  def keyword(x),
    do: {Keyword.get(x, :name), Keyword.get(x, :name, 5), Keyword.has_key?(x, :name)}

  # Lists
  def doubled(x), do: Enum.map(x, &(&1 * 2))
  def asked(x), do: Enum.map(x, &ask/1)
  def each_asked(x), do: Enum.each(x, fn y -> ask(y) end)
  def kept(x), do: {Enum.filter(x, &is_integer/1), Enum.reject(x, &is_integer/1)}
  def any(x), do: {Enum.any?(x, &(&1 == 1)), Enum.all?(x, &(&1 == 1)), Enum.any?(x), Enum.all?(x)}
  def any_asked(x), do: Enum.any?(x, &ask/1)
  def found(x), do: {Enum.find(x, &is_integer/1), Enum.find(x, :none, &is_nil/1)}
  def total(x), do: Enum.reduce(x, 0, fn a, b -> a + b end)
  def total_first(x), do: Enum.reduce(x, fn a, b -> {a, b} end)
  def summed(x), do: Enum.sum(x)
  def counted(x), do: {Enum.count(x), Enum.empty?(x)}
  def turned(x), do: Enum.reverse(x)
  def member(x), do: {1 in x, Enum.member?(x, 1.0)}
  def indexed(x), do: Enum.with_index(x)
  def joined(x), do: {Enum.join(x), Enum.join(x, "-"), Enum.map_join(x, "+", &inspect/1)}
  def flat(x), do: Enum.flat_map(x, &[&1, &1])

  def until(x) do
    Enum.reduce_while(x, [], fn y, seen ->
      if is_integer(y), do: {:cont, [y | seen]}, else: {:halt, {y, seen}}
    end)
  end

  def comprehension(x), do: for(y <- x, is_integer(y), do: y + 1)
  def comprehension_pattern(x), do: for({:ok, y} <- x, do: y)
  def comprehension_two(x), do: for(a <- [1, 2], b <- x, do: {a, b})
  def comprehension_map(x), do: for(a <- [1, 2], into: %{}, do: {a, x})

  # Recursion
  def recursion([]), do: 0
  def recursion([x | rest]), do: 1 + recursion(rest) + if(x == 1, do: 1, else: 0)
  def countdown(n) when is_integer(n) and n < 20, do: count(n, [])
  defp count(n, seen) when n <= 0, do: seen
  defp count(n, seen), do: count(n - 1, [n | seen])

  # Functions
  def called(x), do: (fn y -> {y, x} end).(1)
  def captured(x), do: (&add/1).(x)
  def applied(x), do: x.(1)

  def many_clauses(x),
    do:
      (fn
         1 -> :one
         a when is_atom(a) -> a
       end).(x)

  def closures(x), do: twice(fn y -> [x | y] end).([])
  defp twice(f), do: fn y -> f.(f.(y)) end
  def wrong_arity(x), do: Enum.at([fn a, b -> {a, b, x} end], 0).(1)
  def defaults(x), do: with_default(x)
  defp with_default(x, y \\ :default), do: {x, y}
  def same_place(x), do: maker(x) == maker(1)
  defp maker(x), do: fn -> x end
  def missing(x), do: Sequent.Test.Nowhere.run(x)

  # Text
  def text(x), do: "a" <> x
  def text_end(x), do: x <> "z"
  def interpolated(x), do: "<#{x}>"
  def without_prefix("ab" <> rest), do: rest
  def without_prefix(_), do: nil
  def built(x), do: match_built("ab" <> x)
  defp match_built("abc" <> rest), do: {:abc, rest}
  defp match_built("a" <> rest), do: {:a, rest}
  def bytes(x), do: byte_size(x)
  def upcased(x), do: String.upcase(x)
  def split(x), do: String.split(x, ",")
  def as_integer(x), do: String.to_integer(x)
  def packed(x), do: <<x, 1>>
  # Everything is asked before one of the parts turns out not to fit.
  def packed_asks(x), do: <<ask(x), ask(2), ask({:give, x})::binary>>
  def packed_wide(x), do: <<x::16>>
  def odd_bits(x), do: <<x::3>>
  def bit_rest(x), do: <<1, x::bitstring>>
  def one_byte(<<x>>), do: x
  def one_byte(<<x, rest::binary>>), do: {x, rest}
  def one_byte(_), do: nil
  def one_char(<<c::utf8, _::binary>>), do: c
  def one_char(_), do: nil
  def sized(<<n, body::binary-size(n), _::binary>>), do: body
  def sized(_), do: nil

  # Variables that are called like a construct
  def odd_names(with) do
    for = {with, 1}
    receive = for
    {for, receive}
  end

  # Order of effects and failures
  def ask_twice(x), do: {ask(x), ask(:second)}
  def fail_between(x), do: {ask(:first), 1 + x, ask(:last)}
  def fail_first(x), do: {1 + x, ask(:last)}

  # A private function is only reached by its short name.
  @compile {:no_warn_undefined, [{__MODULE__, :paired, 1}, {__MODULE__, :not_there, 1}]}
  defp paired(x), do: {x, x}
  def by_short_name(x), do: paired(x)
  def by_full_name(x), do: {ask(x), __MODULE__.paired(x)}
  def by_full_name_rarely(x), do: if(x == 7, do: __MODULE__.paired(x), else: x)
  def not_defined(x), do: {ask(x), __MODULE__.not_there(x)}
  def captured_by_short_name(x), do: Enum.map([x], &paired/1)
  def captured_by_full_name(x), do: Enum.map([x], &__MODULE__.paired/1)
  def captured_and_left(x), do: {is_function(&__MODULE__.paired/1, 1), x}
  def applied_by_name(x), do: apply(__MODULE__, :by_short_name, [x])
  def applied_to_private(x), do: apply(__MODULE__, :paired, [x])
  def applied_function(x), do: apply(&paired/1, [x])
  def applied_with_too_many(x), do: apply(&paired/1, [x, x])

  def unused(x),
    do:
      (
        _ = 1 + x
        ask(:after)
      )

  def argument_order(x), do: Map.fetch!(ask({:give, %{a: 1}}), ask(x))
  def in_branch(x), do: if(x, do: ask(:yes), else: ask(:no))

  def only_one_branch(x),
    do:
      (
        if(x, do: ask(:yes))
        ask(:end)
      )

  def world_fails(x),
    do:
      (
        ask(x)
        ask(:end)
      )

  # Giving up
  def raises(x), do: if(x == 1, do: raise("one"), else: x)
  def throws(x), do: if(x == 1, do: throw(:one), else: x)

  def rescued(x),
    do:
      (try do
         1 + x
       rescue
         _ -> :rescued
       end)

  def caught(x),
    do:
      (try do
         if(x, do: throw(x), else: :fine)
       catch
         y -> y
       end)

  def finally(x),
    do:
      (try do
         1 + x
       after
         ask(:after)
       end)

  def try_else(x),
    do:
      (try do
         ask(x)
       rescue
         _ -> :no
       else
         1 -> :one
         _ -> 1 + x
       end)
end
