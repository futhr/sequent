defmodule Sequent.Value do
  @moduledoc """
  A value in the program that is being read: its term, and what is known about it.

  Most of a program can be computed while reading it. A field of a map that was just built, or a loop over
  a list that is written in the code, needs no engine. So each value carries what is known, for as long
  as it is known:

    * `{:literal, term}` - exactly this value;
    * `{:tuple, values}`, `{:cons, head, tail}` - built from these values;
    * `{:map, fields}` - a map with exactly these keys, which are all literals;
    * `{:boolean, condition}` - `true` if the condition holds, and otherwise `false`;
    * `{:text, values}` - a binary made by joining these binaries;
    * `{:function, function}` - a function whose code is at hand;
    * `{:either, condition, value, value}` - one of two values;
    * `{:list_of, type}` - a list whose elements have this declared type, see `Sequent.Types`;
    * `{:map_of, type}` - a map of this declared type;
    * `{:changed, map, fields}` - another map with these fields written into it. The keys are literals;
    * `:stacktrace` - it is what `__STACKTRACE__` gives;
    * `nil` - nothing.
  """

  alias Sequent.Program
  alias Sequent.Term

  @enforce_keys [:term]
  defstruct [:term, :known]

  @type known ::
          nil
          | {:literal, term()}
          | {:tuple, [t()]}
          | {:cons, t(), t()}
          | {:map, %{term() => t()}}
          | {:boolean, Term.t()}
          | {:text, [t()]}
          | {:function, function_value()}
          | {:either, Term.t(), t(), t()}
          | {:list_of, Sequent.Types.Form.typed()}
          | {:map_of, Sequent.Types.Form.typed()}
          | {:changed, t(), %{term() => t()}}
          | :stacktrace
  @type t :: %__MODULE__{term: Term.t(), known: known()}

  @typedoc """
  An anonymous function with the variables it took along and the function it is written in, a named one, one with a name that
  does not exist, or any pure function with these types.
  """
  @type function_value ::
          {:fn, clauses :: [Macro.t()], variables :: map(), written_in :: Program.function_id()}
          | {:capture, Program.function_id()}
          | {:absent, mfa()}
          | {:given, [Sequent.Types.Form.typed()], Sequent.Types.Form.typed()}

  @doc "A value about which only its term is known."
  @spec new(Term.t(), known()) :: t()
  def new(term, known \\ nil), do: %__MODULE__{term: term, known: known}

  @doc "The value has this kind. See the table in `Sequent.Term`."
  @spec is(atom(), t()) :: Term.t()
  def is(kind, value) do
    case kind(value) do
      nil -> Term.is(kind, value.term)
      ^kind -> true
      _ -> false
    end
  end

  @doc "The kind of a value, if it is known."
  @spec kind(t()) :: atom() | nil
  def kind(%__MODULE__{known: {:cons, _, _}}), do: :C
  def kind(%__MODULE__{known: {:tuple, _}}), do: :T
  def kind(%__MODULE__{known: {:map, _}}), do: :M
  def kind(%__MODULE__{known: {:map_of, _}}), do: :M
  def kind(%__MODULE__{known: {:changed, _, _}}), do: :M
  def kind(%__MODULE__{known: {:function, _}}), do: :O
  def kind(%__MODULE__{known: {:boolean, _}}), do: :A
  def kind(%__MODULE__{known: {:text, _}}), do: :B
  def kind(%__MODULE__{known: {:literal, []}}), do: :N
  def kind(%__MODULE__{known: {:literal, term}}) when is_integer(term), do: :I
  def kind(%__MODULE__{known: {:literal, term}}) when is_atom(term), do: :A
  def kind(%__MODULE__{known: {:literal, term}}) when is_binary(term), do: :B
  def kind(%__MODULE__{known: {:literal, _}}), do: :O
  def kind(%__MODULE__{term: {kind, _}}) when kind in [:I, :A, :B, :C, :T, :M, :O], do: kind
  def kind(%__MODULE__{term: :N}), do: :N
  def kind(_), do: nil

  @doc "Both values are identical, as with `===`."
  @spec same(t(), t()) :: Term.t()
  def same(%__MODULE__{term: term}, %__MODULE__{term: term}), do: true
  def same(%__MODULE__{known: {:literal, a}}, %__MODULE__{known: {:literal, b}}), do: a === b

  def same(%__MODULE__{known: {:boolean, a}}, %__MODULE__{known: {:boolean, b}}) do
    Term.equal(a, b)
  end

  def same(%__MODULE__{known: {:boolean, a}}, %__MODULE__{known: {:literal, literal}}) do
    case literal do
      true -> a
      false -> Term.negate(a)
      _ -> false
    end
  end

  def same(%__MODULE__{known: {:literal, _}} = a, %__MODULE__{known: {:boolean, _}} = b) do
    same(b, a)
  end

  def same(a, b) do
    {left, right} = {kind(a), kind(b)}

    if (left && right && left != right) || other_keys?(a, b),
      do: false,
      else: Term.equal(a.term, b.term)
  end

  @doc """
  Are these two maps of which all keys are known, and one has a key that the other has not? Then they differ, with `==` as well as with
  `===`, because keys are always compared exactly.

      iex> [a, b] = for keys <- [[:x], [:x, :__struct__]], do: Sequent.Value.new(:N, {:map, Map.new(keys, &{&1, nil})})
      iex> {Sequent.Value.other_keys?(a, b), Sequent.Value.other_keys?(a, a)}
      {true, false}
  """
  @spec other_keys?(t(), t()) :: boolean()
  def other_keys?(%__MODULE__{known: {:map, a}}, %__MODULE__{known: {:map, b}}),
    do: map_size(a) != map_size(b) or not Enum.all?(a, fn {key, _} -> is_map_key(b, key) end)

  def other_keys?(_, _), do: false

  @doc "The condition under which a value is `true`, if it is known to be a boolean."
  @spec condition(t()) :: Term.t() | nil
  def condition(%__MODULE__{known: {:literal, term}}) when is_boolean(term), do: term
  def condition(%__MODULE__{known: {:boolean, condition}}), do: condition
  def condition(_), do: nil

  @doc """
  The Elixir term, if all of it is known.

  A map that names its struct is left out. Library functions treat it by rules that the project can define.
  """
  @spec literal(t()) :: {:ok, term()} | :error
  def literal(%__MODULE__{known: {:literal, term}}), do: {:ok, term}

  def literal(%__MODULE__{known: {:tuple, values}}) do
    with {:ok, terms} <- literals(values), do: {:ok, List.to_tuple(terms)}
  end

  def literal(%__MODULE__{known: {:cons, head, tail}}) do
    with {:ok, head} <- literal(head), {:ok, tail} <- literal(tail), do: {:ok, [head | tail]}
  end

  def literal(%__MODULE__{known: {:map, fields}}) when not is_map_key(fields, :__struct__) do
    with {:ok, terms} <- literals(Map.values(fields)) do
      {:ok, fields |> Map.keys() |> Enum.zip(terms) |> Map.new()}
    end
  end

  def literal(_), do: :error

  @doc "The Elixir terms of several values, if all of them are known."
  @spec literals([t()]) :: {:ok, [term()]} | :error
  def literals(values) do
    Enum.reduce_while(Enum.reverse(values), {:ok, []}, fn value, {:ok, terms} ->
      case literal(value) do
        {:ok, term} -> {:cont, {:ok, [term | terms]}}
        :error -> {:halt, :error}
      end
    end)
  end

  @doc "The elements of a list whose length is known, or `nil`."
  @spec elements(t()) :: [t()] | nil
  def elements(%__MODULE__{known: {:literal, []}}), do: []

  def elements(%__MODULE__{known: {:cons, head, tail}}) do
    with tail when is_list(tail) <- elements(tail), do: [head | tail]
  end

  def elements(_), do: nil

  @doc """
  The declared type of the elements of a list, or `nil`. What a filter lets through has the type that it had before.
  """
  @spec type_of_elements(t()) :: Sequent.Types.Form.typed() | nil
  def type_of_elements(%__MODULE__{known: {:list_of, {:form, {:made, how, source, _}}}}),
    do: if(how in [:kept, :left], do: type_of_elements(source))

  def type_of_elements(%__MODULE__{known: {:list_of, type}}), do: type
  def type_of_elements(_), do: nil

  @doc "Does the value count as true in `if`?"
  @spec truthy(t()) :: Term.t()
  def truthy(%__MODULE__{known: {:literal, term}}), do: term not in [nil, false]
  def truthy(%__MODULE__{known: {:boolean, condition}}), do: condition

  def truthy(value) do
    case kind(value) do
      kind when kind in [nil, :A] -> {:truthy, [value.term]}
      _ -> true
    end
  end

  @doc """
  How much of the value is known. Recursion in a program is followed only while this shrinks.
  """
  @spec weight(t()) :: non_neg_integer()
  def weight(value), do: weight(value, 60)

  defp weight(_, 0), do: 0

  defp weight(%__MODULE__{known: known}, depth) do
    case known do
      {:literal, n} when is_integer(n) and n >= 0 -> 1 + n
      {:literal, _} -> 1
      {:tuple, values} -> 1 + sum(values, depth - 1)
      {:map, fields} -> 1 + sum(Map.values(fields), depth - 1)
      {:cons, head, tail} -> 1 + weight(head, depth - 1) + weight(tail, depth)
      _ -> 0
    end
  end

  defp sum(values, depth), do: values |> Enum.map(&weight(&1, depth)) |> Enum.sum()

  @doc """
  The same map with the term of each value in place of the value.

  Maps of values are compared in this form. What is known about a value can hold other values many times over, and to compare
  or to hash it means to walk through all of that.

      iex> value = Sequent.Value.new({:x, 1}, {:literal, 1})
      iex> Sequent.Value.only_terms(%{0 => value, steps: 2})
      %{0 => {:x, 1}, steps: 2}
  """
  @spec only_terms(map()) :: map()
  def only_terms(map) do
    Map.new(map, fn
      {key, %__MODULE__{term: term}} -> {key, term}
      other -> other
    end)
  end
end
