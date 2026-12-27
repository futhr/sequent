defmodule Sequent.Term do
  @moduledoc """
  Builds and simplifies the terms in a solver question.

  A term is plain data: an integer, a boolean, a constant, a generated symbol `{:x, 7}`, or an application
  `{operator, arguments}`. Nothing in it comes from the text of a user's program, so no name or string
  of a program can ever be read as a command by the engine.

  ## How Elixir values are written

  Every Elixir value has the one sort `V`, with a case for each kind of value:

  | Term | Elixir value |
  |------|--------------|
  | `{:I, [n]}` | the integer `n` |
  | `{:A, [k]}` | an atom; `k` is its number in this question |
  | `{:B, [k]}` | a binary; `k` stands for its content |
  | `:N` | `[]` |
  | `{:C, [h, t]}` | `[h \\| t]` |
  | `{:T, [elements]}` | a tuple |
  | `{:M, [k]}` | a map; its content is the array `{:cont, [k]}` |
  | `{:O, [k]}` | anything else: a float, a function, a process id, an odd bitstring |

  Two values are identical in Elixir (`===`) exactly when their terms are equal in the engine.

  The functions here build terms and simplify what is already decided. That keeps questions small.
  They are the only place where a term is simplified.
  """

  @type symbol :: {:x, non_neg_integer()} | {:f, non_neg_integer()}
  @type t :: integer() | boolean() | atom() | symbol() | {operator(), [t()]}
  @type operator :: atom() | {:is, atom()} | symbol()

  @constants [:N, :TN, :none]
  @kinds [:I, :A, :B, :C, :T, :M, :O]

  @doc """
  All of these hold.

      iex> Sequent.Term.all([true, {:x, 1}])
      {:x, 1}
      iex> Sequent.Term.all([{:x, 1}, false])
      false
      iex> Sequent.Term.all([{:x, 1}, {:not, [{:x, 1}]}])
      false
  """
  @spec all([t()]) :: t()
  def all(terms), do: join(terms, :and, true, false)

  @doc """
  At least one of these holds.

      iex> Sequent.Term.any([false, {:x, 1}, {:x, 1}])
      {:x, 1}
  """
  @spec any([t()]) :: t()
  def any(terms), do: join(terms, :or, false, true)

  # Most of the time a long list gets one more term, so this takes care to look at each term as seldom as it can.
  defp join(terms, operator, neutral, final) do
    case join(terms, operator, neutral, final, []) do
      :final -> final
      [] -> neutral
      [term] -> term
      terms -> {operator, :lists.reverse(terms)}
    end
  end

  defp join(_, _, _, _, :final), do: :final
  defp join([], _, _, _, found), do: found

  defp join([neutral | rest], operator, neutral, final, found),
    do: join(rest, operator, neutral, final, found)

  defp join([final | _], _, _, final, _), do: :final

  # What was joined before has neither duplicates nor opposites in it, and neither `true` nor `false`.
  defp join([{operator, inner} | rest], operator, neutral, final, []),
    do: join(rest, operator, neutral, final, :lists.reverse(inner))

  defp join([{operator, inner} | rest], operator, neutral, final, found),
    do: join(rest, operator, neutral, final, join(inner, operator, neutral, final, found))

  defp join([term | rest], operator, neutral, final, found) do
    cond do
      :lists.member(term, found) -> join(rest, operator, neutral, final, found)
      # `if a == b` fails if this is neither true nor false. Without this line the engine would be asked about it each time.
      :lists.member(negate(term), found) -> :final
      true -> join(rest, operator, neutral, final, [term | found])
    end
  end

  @doc """
  The opposite.

      iex> Sequent.Term.negate({:not, [{:x, 1}]})
      {:x, 1}
  """
  @spec negate(t()) :: t()
  def negate(true), do: false
  def negate(false), do: true
  def negate({:not, [term]}), do: term
  def negate(term), do: {:not, [term]}

  @doc "The first term if the condition holds, and otherwise the second."
  @spec if_then(t(), t(), t()) :: t()
  def if_then(true, yes, _), do: yes
  def if_then(false, _, no), do: no
  def if_then(_, same, same), do: same
  def if_then(condition, true, false), do: condition
  def if_then(condition, false, true), do: negate(condition)
  def if_then(condition, true, no), do: any([condition, no])
  def if_then(condition, false, no), do: all([negate(condition), no])
  def if_then(condition, yes, false), do: all([condition, yes])
  def if_then(condition, yes, true), do: any([negate(condition), yes])
  def if_then(condition, yes, no), do: {:ite, [condition, yes, no]}

  @doc "Both terms are the same value."
  @spec equal(t(), t()) :: t()
  def equal(same, same), do: true
  def equal(a, b) when is_integer(a) and is_integer(b), do: false
  def equal(a, b) when is_boolean(a), do: if(a, do: b, else: negate(b))
  def equal(a, b) when is_boolean(b), do: equal(b, a)

  def equal({kind, [a]}, {kind, [b]}) when kind in [:I, :A, :B, :M, :O], do: equal(a, b)

  def equal({kind, _}, {other, _})
      when kind in @kinds and other in @kinds and kind != other,
      do: false

  def equal(constant, term) when constant in @constants, do: is(constant, term)
  def equal(term, constant) when constant in @constants, do: is(constant, term)

  def equal(a, b), do: {:=, [a, b]}

  @doc "The value has this kind. Kinds without fields are compared directly."
  @spec is(atom(), t()) :: t()
  def is(kind, term) when kind in @constants, do: equal_constant(kind, term)
  def is(kind, {kind, _}), do: true
  def is(_, {kind, _}) when kind in @kinds or kind in [:TC, :some], do: false
  def is(_, constant) when constant in @constants, do: false
  def is(kind, term), do: {{:is, kind}, [term]}

  defp equal_constant(constant, constant), do: true
  defp equal_constant(_, constant) when constant in @constants, do: false

  defp equal_constant(_, {kind, _}) when kind in @kinds or kind in [:TC, :some],
    do: false

  defp equal_constant(constant, term), do: {:=, [term, constant]}

  @doc "A field of a value. A field of a value that was just built is read off."
  @spec field(atom(), t()) :: t()
  def field(:hd, {:C, [head, _]}), do: head
  def field(:tl, {:C, [_, tail]}), do: tail
  def field(:ts, {:T, [elements]}), do: elements
  def field(:th, {:TC, [head, _]}), do: head
  def field(:tt, {:TC, [_, tail]}), do: tail
  def field(:val, {:some, [value]}), do: value
  def field(:i, {:I, [n]}), do: n
  def field(:b, {:B, [k]}), do: k
  def field(:m, {:M, [k]}), do: k
  def field(:o, {:O, [k]}), do: k
  def field(name, term), do: {name, [term]}

  @doc """
  The generated symbols that occur in a term.

      iex> Sequent.Term.symbols({:and, [{:x, 1}, {{:f, 2}, [{:x, 1}]}]}) |> Enum.sort()
      [{:f, 2}, {:x, 1}]
  """
  @spec symbols(t()) :: [symbol()]
  def symbols(term), do: term |> symbols([]) |> Enum.uniq()

  defp symbols({kind, number} = symbol, found) when kind in [:x, :f] and is_integer(number) do
    [symbol | found]
  end

  defp symbols({operator, arguments}, found) do
    found = if match?({:f, _}, operator), do: [operator | found], else: found
    Enum.reduce(arguments, found, &symbols/2)
  end

  defp symbols(_, found), do: found

  @doc "The number of nodes of a term."
  @spec size(t()) :: pos_integer()
  def size({operator, arguments}) when is_list(arguments) and operator != :x,
    do: 1 + Enum.sum_by(arguments, &size/1)

  def size(_), do: 1

  @doc "Is the term larger than this many nodes? Stops counting as soon as that is clear."
  @spec larger?(t(), non_neg_integer()) :: boolean()
  def larger?(term, limit), do: count(term, limit) < 0

  defp count(_, left) when left < 0, do: left

  defp count({operator, arguments}, left) when is_list(arguments) and operator != :x do
    Enum.reduce_while(arguments, left - 1, fn argument, left ->
      left = count(argument, left)
      if left < 0, do: {:halt, left}, else: {:cont, left}
    end)
  end

  defp count(_, left), do: left - 1

  @doc """
  Writes a term in SMT-LIB syntax.

      iex> IO.iodata_to_binary(Sequent.Term.print({:=, [{:x, 3}, {:I, [-2]}]}))
      "(= x3 (I (- 2)))"
  """
  @spec print(t()) :: iodata()
  def print(number) when is_integer(number) and number < 0, do: ["(- ", "#{-number}", ")"]
  def print(number) when is_integer(number), do: Integer.to_string(number)
  def print(word) when is_atom(word), do: Atom.to_string(word)
  def print({kind, number}) when kind in [:x, :f] and is_integer(number), do: "#{kind}#{number}"

  def print({operator, arguments}) do
    ["(", operator(operator), Enum.map(arguments, &[" ", print(&1)]), ")"]
  end

  defp operator({:is, kind}), do: ["(_ is ", Atom.to_string(kind), ")"]
  defp operator({kind, number}), do: "#{kind}#{number}"
  defp operator(name), do: Atom.to_string(name)
end
