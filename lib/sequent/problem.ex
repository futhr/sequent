defmodule Sequent.Problem do
  @moduledoc """
  Builds an SMT-LIB question from a claim and its reachable assumptions.

  Sequent asks whether the negated claim has a model. A checked proof that no
  model exists establishes the claim under those assumptions. Omitting an
  unrelated fact keeps the question small.

  ## Products and divisions

  For a product or quotient with unknown operands, Sequent can also ask a weaker
  question. It replaces the operation with a function that always gives the same
  answer for the same operands. A proof that works for every such function also
  works for the real operation.
  """

  alias Sequent.State
  alias Sequent.Term

  @enforce_keys [:text, :reference]
  defstruct [:text, :reference, :simpler]

  @typedoc """
  `:text` is for the engine. `:reference` is the same problem without hints, for the checker. `:simpler` is the question
  that knows nothing about products and divisions of unknown numbers, or `nil` if there are none.
  """
  @type t :: %__MODULE__{text: iodata(), reference: iodata(), simpler: iodata() | nil}

  # `ueq` and `ult` stand for "equal with ==" and "smaller in term order" where that is not decided here. Values that
  # are not `alike` are never equal. Functions are, because 1 and 1.0 can be among the values they took along.
  # `quot` divides as the VM does: towards zero.
  @prelude """
  (set-logic ALL)
  (declare-datatypes ((V 0) (Elements 0))
   (((I (i Int)) (A (a Int)) (B (b Int)) (N) (C (hd V) (tl V)) (T (ts Elements)) (M (m Int)) (O (o Int)))
    ((TN) (TC (th V) (tt Elements)))))
  (declare-datatypes ((Entry 0)) (((none) (some (val V)))))
  (declare-fun cont (Int) (Array V Entry))
  (declare-fun mk ((Array V Entry)) Int)
  (declare-const nomap (Array V Entry))
  (declare-fun blen (Int) Int)
  (declare-fun kind (Int) Int)
  (declare-fun ueq (V V) Bool)
  (declare-fun ult (V V) Bool)
  (define-fun truthy ((x V)) Bool (and (not (= x (A 0))) (not (= x (A 2)))))

  (define-fun num ((x V)) Bool (or ((_ is I) x) (and ((_ is O) x) (= (kind (o x)) 0))))
  (define-fun alike ((x V) (y V)) Bool (or (and (num x) (num y) (not (and ((_ is I) x) ((_ is I) y)))) (and ((_ is C) x) ((_ is C) y)) (and ((_ is T) x) ((_ is T) y)) (and ((_ is M) x) ((_ is M) y)) (and ((_ is O) x) ((_ is O) y) (= (kind (o x)) 2) (= (kind (o y)) 2))))
  (define-fun loose ((x V) (y V)) Bool (or (= x y) (and (alike x y) (ueq x y))))
  (define-fun less ((x V) (y V)) Bool (ite (and ((_ is I) x) ((_ is I) y)) (< (i x) (i y)) (and (not (= x y)) (ult x y))))
  (define-fun quot ((x Int) (y Int)) Int (ite (>= x 0) (ite (> y 0) (div x y) (- (div x (- y)))) (ite (> y 0) (- (div (- x) y)) (div (- x) (- y)))))
  """

  @some_numbers """
  (declare-fun some_quot (Int Int) Int)
  (declare-fun some_product (Int Int) Int)
  """

  @sorts %{V: "V", Bool: "Bool", Int: "Int", Entry: "Entry", Array: "(Array V Entry)"}

  @doc """
  The question "does the claim always hold?", given what the state knows.

  `assuming:` adds conditions under which the claim is asked. `example: true` says of each key in the question that a map
  without keys does not have it. A proof does without that, but the values with which a claim fails would make no sense.
  """
  @spec holds(State.t(), Term.t(), keyword()) :: t()
  def holds(state, claim, opts \\ []) do
    goals = [Term.negate(claim) | Keyword.get(opts, :assuming, [])]
    items = state.items |> Enum.reverse() |> relevant(goals)

    text = [
      @prelude,
      text(items, if(opts[:example], do: goals ++ no_keys(items, goals), else: goals))
    ]

    simple = {Enum.map(items, &simpler/1), Enum.map(goals, &some_number/1)}

    simpler =
      if simple != {items, goals},
        do: [@prelude, @some_numbers, text(elem(simple, 0), elem(simple, 1))]

    %__MODULE__{text: text, reference: text, simpler: simpler}
  end

  defp no_keys(items, goals) do
    keys = [items, goals] |> keys([]) |> Enum.uniq()
    for key <- keys, do: {:=, [{:select, [:nomap, key]}, :none]}
  end

  defp keys([first | rest], found), do: keys(rest, keys(first, found))
  defp keys({:define, _, _, term}, found), do: keys(term, found)
  defp keys({:fact, _, term}, found), do: keys(term, found)

  defp keys({operator, [_, key | _] = arguments}, found) when operator in [:select, :store],
    do: keys(arguments, [key | found])

  defp keys({_, arguments}, found) when is_list(arguments), do: keys(arguments, found)
  defp keys(_, found), do: found

  defp text(items, goals) do
    [
      Enum.map(items, &line/1),
      Enum.map(goals, &["(assert ", Term.print(&1), ")\n"]),
      "(check-sat)\n"
    ]
  end

  defp simpler({:define, symbol, sort, term}), do: {:define, symbol, sort, some_number(term)}
  defp simpler({:fact, owner, term}), do: {:fact, owner, some_number(term)}
  defp simpler(item), do: item

  defp some_number({:quot, [x, y]}) when not is_integer(y),
    do: {:some_quot, [some_number(x), some_number(y)]}

  defp some_number({:*, [x, y]}) when not is_integer(x) and not is_integer(y),
    do: {:some_product, Enum.sort([some_number(x), some_number(y)])}

  defp some_number({operator, arguments}) when is_list(arguments),
    do: {operator, Enum.map(arguments, &some_number/1)}

  defp some_number(term), do: term

  defp line({:declare, symbol, sorts, sort}) do
    sorts = sorts |> Enum.map(&@sorts[&1]) |> Enum.intersperse(" ")
    ["(declare-fun ", Term.print(symbol), " (", sorts, ") ", @sorts[sort], ")\n"]
  end

  defp line({:define, symbol, sort, term}) do
    ["(define-fun ", Term.print(symbol), " () ", @sorts[sort], " ", Term.print(term), ")\n"]
  end

  defp line({:fact, _, term}), do: ["(assert ", Term.print(term), ")\n"]

  # -- What the goal can reach -------------------------------------------------------------------

  defp relevant(items, goals) do
    index = index(items, defined(items))
    reached = goals |> Enum.flat_map(&Term.symbols/1) |> reach(index, %{})
    maps? = Enum.any?(items, &builds_map?(&1, reached))
    Enum.filter(items, &keep?(&1, reached, maps?))
  end

  # A fact can be no more than a name, such as "the `@requires` holds". What it is about stands in the definition.
  defp defined(items) do
    for {:define, symbol, _, term} <- items, into: %{}, do: {symbol, Term.symbols(term)}
  end

  defp about(symbol, defined) when is_map_key(defined, symbol),
    do: [symbol | Map.fetch!(defined, symbol)]

  defp about(term, _), do: Term.symbols(term)

  # For each symbol, the symbols that come with it: those in its definition and in its facts.
  defp index(items, defined) do
    Enum.reduce(items, %{}, fn
      {:declare, _, _, _}, index ->
        index

      {:define, symbol, _, _}, index ->
        link(index, [symbol], Map.fetch!(defined, symbol))

      {:fact, :maps, _}, index ->
        index

      {:fact, nil, term}, index ->
        symbols = about(term, defined)
        link(index, symbols, symbols)

      {:fact, owner, term}, index ->
        link(index, [owner], Term.symbols(term))
    end)
  end

  defp link(index, from, to) do
    Enum.reduce(from, index, fn symbol, index ->
      Map.update(index, symbol, [to], &[to | &1])
    end)
  end

  defp reach([], _, reached), do: reached

  defp reach([symbol | rest], index, reached) do
    if is_map_key(reached, symbol) do
      reach(rest, index, reached)
    else
      # Only membership matters here. The final filter preserves declaration order.
      pending = Enum.reduce(Map.get(index, symbol, []), rest, &++/2)
      reach(pending, index, Map.put(reached, symbol, true))
    end
  end

  defp builds_map?({:fact, owner, _}, reached) when is_tuple(owner) do
    is_map_key(reached, owner)
  end

  defp builds_map?(_, _), do: false

  defp keep?({:declare, symbol, _, _}, reached, _), do: is_map_key(reached, symbol)
  defp keep?({:define, symbol, _, _}, reached, _), do: is_map_key(reached, symbol)

  # Facts about map contents are needed only where a map is built and compared.
  defp keep?({:fact, :maps, term}, reached, maps?) do
    maps? and term |> Term.symbols() |> Enum.all?(&is_map_key(reached, &1))
  end

  defp keep?({:fact, nil, term}, reached, _) do
    case Term.symbols(term) do
      [] -> true
      symbols -> Enum.any?(symbols, &is_map_key(reached, &1))
    end
  end

  defp keep?({:fact, owner, _}, reached, _), do: is_map_key(reached, owner)
end
