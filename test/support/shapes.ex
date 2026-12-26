defmodule Sequent.Test.Shapes do
  @moduledoc """
  Functions on lists and trees. The first word of a name says what the sweep must answer for "keeps its `@spec`".

  `fits` is `proved`. `trap` must never be, because the function breaks its `@spec` for some input.
  """

  @type tree :: :leaf | {:node, tree(), integer(), tree()}
  @type names :: :leaf | {:node, names(), atom(), names()}
  @type deep(a) :: [[[[[a]]]]]
  @type nested :: integer() | [nested()]
  @type person :: %{name: String.t(), friends: [person()]}

  @spec fits_same([pos_integer()]) :: [integer()]
  def fits_same(list), do: list

  @spec fits_mirror(tree()) :: tree()
  def fits_mirror(:leaf), do: :leaf
  def fits_mirror({:node, left, n, right}), do: {:node, fits_mirror(right), n, fits_mirror(left)}

  @spec fits_left(tree()) :: tree()
  def fits_left({:node, {:node, left, _, _}, _, _}), do: left
  def fits_left(tree), do: tree

  @spec fits_insert(tree(), integer()) :: tree()
  def fits_insert(:leaf, n), do: {:node, :leaf, n, :leaf}

  def fits_insert({:node, left, m, right}, n) when n < m,
    do: {:node, fits_insert(left, n), m, right}

  def fits_insert({:node, left, m, right}, n), do: {:node, left, m, fits_insert(right, n)}

  @spec fits_rest([integer(), ...]) :: [integer()]
  def fits_rest([_ | rest]), do: rest

  @spec fits_deep(deep(integer())) :: deep(integer())
  def fits_deep(list), do: list

  @spec fits_inner(nested()) :: nested()
  def fits_inner([first | _]), do: first
  def fits_inner(other), do: [other, 1]

  @spec fits_friend(person()) :: person() | nil
  def fits_friend(%{friends: [friend | _]}), do: friend
  def fits_friend(_), do: nil

  @spec trap_positive([integer()]) :: [pos_integer()]
  def trap_positive(list), do: list

  @spec trap_not_empty([integer()]) :: [integer(), ...]
  def trap_not_empty(list), do: list

  @spec trap_one_wrong(tree()) :: tree()
  def trap_one_wrong(:leaf), do: :leaf
  def trap_one_wrong({:node, left, _, right}), do: {:node, trap_one_wrong(left), :wrong, right}

  @spec trap_other_tree(tree()) :: names()
  def trap_other_tree(tree), do: tree

  # The two types differ only far inside.
  @spec trap_deep(deep(integer())) :: deep(non_neg_integer())
  def trap_deep(list), do: list

  @spec trap_improper(integer()) :: [integer()]
  def trap_improper(n), do: [n | n]

  @spec trap_tail([integer()]) :: [integer()]
  def trap_tail([first | rest]), do: [first, rest]
  def trap_tail([]), do: []

  @spec trap_far([integer()]) :: [pos_integer()]
  def trap_far([a, b, c | rest]) when a > 0 and b > 0 and c > 0, do: [a, b, c | rest]
  def trap_far(_), do: []

  @spec trap_inner(nested()) :: [integer()]
  def trap_inner([first | rest]), do: [first | trap_inner(rest)]
  def trap_inner(_), do: []

  @spec trap_friend(person()) :: %{name: atom(), friends: [person()]}
  def trap_friend(%{friends: [friend | _]}), do: friend
  def trap_friend(person), do: %{person | name: :nobody}
end
