defmodule Sequent.State do
  @moduledoc """
  Tracks symbolic values, path conditions and effects during evaluation.

  A state is an ordinary value. To give up on a function half-way, the reader keeps the state from before and
  drops the new one, and with it all that was learned in between.

  ## What happened so far

  Three things are tracked in the order in which the program does them:

    * `path` - the conditions under which this point is reached, each with its name and as it was written;
    * `raised` - the condition under which something has raised on the way here. After that nothing else
      happens, whatever the text of the program says;
    * `history` - what the outside world was asked, oldest call innermost. A call made after a raise is not
      part of it.

  `before` is the part of `raised` that comes from outside the current branch.
  """

  alias Sequent.Program
  alias Sequent.Reader
  alias Sequent.Term
  alias Sequent.Types
  alias Sequent.Value

  # A struct with more than 32 fields is slower, and this one changes at every step.
  @enforce_keys [:program, :fuel, :settings]
  defstruct [
    :program,
    :fuel,
    :settings,
    :module,
    :function,
    side: :new,
    line: 0,
    env: %{},
    stack: [],
    path: [],
    raised: false,
    before: false,
    history: :N,
    items: [],
    next: 0,
    literals: %{},
    atoms: %{false: 0, true: 1, nil: 2},
    functions: %{},
    facts: MapSet.new(),
    unknowns: [],
    sites: [],
    assumed: MapSet.new(),
    trusted: MapSet.new(),
    ends: MapSet.new(),
    calls: [],
    walks: MapSet.new(),
    closures: %{},
    made: [],
    too_big: MapSet.new(),
    types: %{unchecked: [], parts: 0, open: [], opened: MapSet.new(), members: %{}},
    equations: %{
      split: MapSet.new(),
      read: %{},
      unfolded: [],
      limited: false,
      conditions: %{},
      ensured: [],
      same: %{},
      facts: [],
      laws: [],
      asked: nil,
      products: %{seen: [], by: []},
      patterns: %{},
      alike: %{},
      looks: []
    }
  ]

  @typedoc """
  A place in the source. When the program is inside library code, this is the place in the project from where it was
  called, and `inside` is the library function.
  """
  @type position :: %{
          side: Program.side(),
          module: module(),
          line: non_neg_integer(),
          inside: mfa() | nil
        }
  @type unknown :: %{what: term(), at: position()}

  @typedoc """
  A place that may fail, the condition under which it is the first to fail, and what goes wrong. `cause` is the condition
  that was given to `raise_if/3`. `written_in` is the module whose code was being read, which can be one of the library.
  """
  @type site :: %{
          when: Term.t(),
          reason: term(),
          at: position(),
          cause: Term.t(),
          written_in: module()
        }

  @typedoc "A function that is being read, its arguments and how large they were, and where it was called."
  @type frame :: %{
          function: Program.function_id(),
          arguments: [Term.t()],
          sizes: [term()],
          side: Program.side(),
          module: module(),
          line: non_neg_integer()
        }
  @type sort :: :V | :Bool | :Int | :Entry | :Array

  @typedoc "One line of the problem. A fact with an owner matters only when its owner is used."
  @type item ::
          {:declare, Term.symbol(), [sort()], sort()}
          | {:define, Term.symbol(), sort(), Term.t()}
          | {:fact, Term.symbol() | :maps | nil, Term.t()}

  @typedoc """
  What one check has collected. The fields that are not explained above:

    * `fuel` - steps left; `settings` - what was asked for, see `new/2`;
    * `side`, `module`, `function`, `line` - where the code stands that is being read;
    * `env` - the values of variables; `stack` - the functions that are being read;
    * `trusted`, `assumed` - the functions whose `@spec` was believed, in general or for some types, and those that were
      taken to behave the same;
    * `items`, `facts` - the lines of the problem; `literals`, `atoms`, `functions` - the numbers and symbols
      handed out;
    * `unknowns`, `sites`, `walks` - what was not understood, what may raise, and which values were walked by
      a library function or which functions were replaced by a model, see `walked/1`;
    * `closures`, `made` - the places where anonymous functions were made, and those that were made;
    * `too_big` - functions that did not fit into `call_fuel`;
    * `ends`, `calls` - the functions that were taken to return, and the calls of project functions that were not followed;
    * `types` - what `Sequent.Types` notes: parts of a type that were not understood, how many may still be read, the types
      that are being read, and the values of which a type is known;
    * `equations` - the values that may be split into their shapes, the calls whose equation is there already, for each
      of them the calls that the function makes to itself, what `@requires` says about the arguments of a call, the
      functions whose `@ensures` was believed, which values were compared, see `note_same/3`, the facts that were used, the
      laws that were taken to hold, the claim that was proved, which numbers were multiplied or divided by, see
      `Sequent.Primitives.Products`, the regular expressions in the code, see `Sequent.Primitives.Patterns`, and what each `case` and `else` gets, see `look/3`.
  """
  @type t :: %__MODULE__{}

  @default_fuel 6_000
  @settings %{
    call_fuel: 1_500,
    repeatable: false,
    longhand: false,
    assume: :nothing,
    trust_specs: false,
    generic_specs: false,
    trust_ends: false,
    trust_ensures: false,
    distrusted_specs: [],
    distrusted_ends: [],
    distrusted_ensures: [],
    equations: false,
    read_packages: true,
    looks: false
  }
  # A term with more nodes than this gets a name of its own, so that nothing is written out twice.
  @unnamed 6

  @doc """
  Starts reading at some function of a side.

  Options:

    * `:fuel`, `:call_fuel` - the number of steps for the whole question, and for one callee before it is left unread;
    * `:repeatable` - is the outside world asked in the same way by two versions?
    * `:longhand` - are short forms such as `Enum.map_join/3` read as what they stand for, see `Sequent.Longhand`?
    * `:assume` - which edited functions are taken to behave the same, see `Sequent.Against`;
    * `:trust_specs` - is a `@spec` of the project believed?
    * `:generic_specs` - is a general `@spec` also believed for the types at hand, see `Sequent.Types.Generic`?
    * `:trust_ends` - is a function of the project taken to return for all arguments that its `@spec` allows?
    * `:trust_ensures` - is a function of the project taken to keep its `@ensures`? This can also be a set of functions;
    * `:distrusted_specs`, `:distrusted_ends`, `:distrusted_ensures` - functions for which these three are not done;
    * `:equations` - is a recursive function an unknown with equations, as a proof by induction needs it?
    * `:read_packages` - is the code of functions outside of the project read, when they have no model?
    * `:looks` - are the values noted that a `case` or the `else` of a `with` gets? See `Sequent.Unhandled`.
  """
  @spec new(Program.t(), keyword()) :: t()
  def new(program, opts \\ []) do
    settings = Map.merge(@settings, opts |> Keyword.delete(:fuel) |> Map.new())

    %__MODULE__{
      program: program,
      fuel: Keyword.get(opts, :fuel, @default_fuel),
      settings: settings
    }
  end

  @doc "Uses up one step. Throws when none is left."
  @spec step(t()) :: t()
  def step(%__MODULE__{fuel: 0}), do: throw({:sequent, :out_of_fuel})
  def step(state), do: %{state | fuel: state.fuel - 1}

  @doc "Notes where in the source the program is."
  @spec at(t(), keyword()) :: t()
  def at(state, meta), do: %{state | line: meta[:line] || state.line}

  @doc "Where the program is, seen from the project."
  @spec position(t()) :: position()
  def position(state) do
    outside(state.program, state.stack, %{
      side: state.side,
      module: state.module,
      line: state.line,
      inside: nil
    })
  end

  # The outermost function is the one that is being asked about. It is never left.
  defp outside(program, [frame | [_ | _] = rest], position) do
    if Program.own?(program, position.module) do
      position
    else
      {_, module, name, arity} = frame.function

      outside(program, rest, %{
        side: frame.side,
        module: frame.module,
        line: frame.line,
        inside: {module, name, arity}
      })
    end
  end

  defp outside(_, _, position), do: position

  @doc "Gives values to variables."
  @spec bind(t(), %{term() => Value.t()}) :: t()
  def bind(state, variables), do: %{state | env: Map.merge(state.env, variables)}

  @doc "The value of a variable."
  @spec variable(t(), {atom(), keyword(), atom()}) :: {:ok, Value.t()} | :error
  def variable(state, variable), do: Map.fetch(state.env, Reader.variable(variable))

  # -- Names and facts --------------------------------------------------------------------------

  @doc "A new symbol that can be anything of its sort."
  @spec fresh(t(), sort()) :: {Term.t(), t()}
  def fresh(state, sort) do
    symbol = {:x, state.next}
    {symbol, add(%{state | next: state.next + 1}, {:declare, symbol, [], sort})}
  end

  @doc "Gives a large term a short name. A small one stays as it is."
  @spec name(t(), Term.t(), sort()) :: {Term.t(), t()}
  def name(state, term, sort) do
    if Term.larger?(term, @unnamed) do
      symbol = {:x, state.next}
      {symbol, add(%{state | next: state.next + 1}, {:define, symbol, sort, term})}
    else
      {term, state}
    end
  end

  @doc "Gives the term of a value a short name. What is known about it stays."
  @spec name_value(t(), Value.t()) :: {Value.t(), t()}
  def name_value(state, %Value{term: long} = value) do
    {short, state} = name(state, long, :V)

    # The types that it was assumed to have are kept by its term.
    case state.types.members do
      %{^long => types} when short != long ->
        {%{value | term: short}, put_in(state.types.members[short], types)}

      _ ->
        {%{value | term: short}, state}
    end
  end

  @doc """
  An unknown function that gives equal results for equal arguments.

  The same key, sort and number of arguments give the same function.
  """
  @spec apply_unknown(t(), term(), sort(), [Term.t()]) :: {Term.t(), t()}
  def apply_unknown(state, key, sort, arguments) do
    id = {key, sort, length(arguments)}

    case state.functions do
      %{^id => symbol} ->
        {application(symbol, arguments), state}

      functions ->
        symbol = {if(arguments == [], do: :x, else: :f), state.next}
        sorts = Enum.map(arguments, fn _ -> :V end)
        state = %{state | next: state.next + 1, functions: Map.put(functions, id, symbol)}
        {application(symbol, arguments), add(state, {:declare, symbol, sorts, sort})}
    end
  end

  defp application(symbol, []), do: symbol
  defp application(symbol, arguments), do: {symbol, arguments}

  @doc """
  Adds something that holds for every run of the program.

  A fact with an owner is left out of a question that does not use the owner. Leaving a fact out can lose
  a proof. It can never create one.
  """
  @spec fact(t(), Term.t(), Term.symbol() | :maps | nil) :: t()
  def fact(state, term, owner \\ nil)
  def fact(state, true, _), do: state

  def fact(state, term, owner) do
    if MapSet.member?(state.facts, {owner, term}) do
      state
    else
      add(%{state | facts: MapSet.put(state.facts, {owner, term})}, {:fact, owner, term})
    end
  end

  defp add(state, item), do: %{state | items: [item | state.items]}

  @doc """
  Was this said before, as something that holds for every run? `false` means that it is not known.

  A fact counts in all branches, wherever it was found. So a fact, and what is noted about a value, may lean on this but
  never on `known_here?/2`.
  """
  @spec known?(t(), Term.t()) :: boolean()
  def known?(_, condition) when is_boolean(condition), do: condition
  def known?(state, {:and, conditions}), do: Enum.all?(conditions, &known?(state, &1))
  def known?(state, condition), do: MapSet.member?(state.facts, {nil, condition})

  @doc "Is this known at this place, because it holds for every run or because the program only comes here when it does?"
  @spec known_here?(t(), Term.t()) :: boolean()
  def known_here?(_, condition) when is_boolean(condition), do: condition
  def known_here?(state, {:and, conditions}), do: Enum.all?(conditions, &known_here?(state, &1))

  def known_here?(state, condition) do
    known?(state, condition) or
      Enum.any?(state.path, fn {name, written} ->
        condition in [name, written] or part?(condition, name) or part?(condition, written)
      end)
  end

  defp part?(condition, {:and, conditions}), do: condition in conditions
  defp part?(_, _), do: false

  @doc "The names of the conditions under which this point is reached."
  @spec path(t()) :: [Term.t()]
  def path(state), do: Enum.map(state.path, &elem(&1, 0))

  # -- Literals ---------------------------------------------------------------------------------

  @doc "The value of an Elixir term that is written in the program."
  @spec literal(t(), term()) :: {Value.t(), t()}
  def literal(state, term) when is_integer(term) do
    {Value.new({:I, [term]}, {:literal, term}), state}
  end

  def literal(state, term) when is_atom(term) do
    {number, state} = atom_number(state, term)
    {Value.new({:A, [number]}, {:literal, term}), state}
  end

  def literal(state, []), do: {Value.new(:N, {:literal, []}), state}

  def literal(state, term) when is_binary(term) do
    {number, state} = literal_number(state, :binary, term)
    state = fact(state, {:=, [{:blen, [number]}, byte_size(term)]})
    {Value.new({:B, [number]}, {:literal, term}), state}
  end

  def literal(state, term) when is_float(term) do
    {number, state} = literal_number(state, :float, term)
    state = fact(state, {:=, [{:kind, [number]}, 0]})
    {Value.new({:O, [number]}, {:literal, term}), state}
  end

  def literal(state, [head | tail]) do
    {head, state} = literal(state, head)
    {tail, state} = literal(state, tail)
    cons(state, head, tail)
  end

  def literal(state, term) when is_tuple(term) do
    {values, state} = literals(state, Tuple.to_list(term))
    tuple(state, values)
  end

  def literal(state, term) when is_map(term) do
    {pairs, state} =
      Enum.map_reduce(Map.to_list(term), state, fn {key, value}, state ->
        {key, state} = literal(state, key)
        {value, state} = literal(state, value)
        {{key, value}, state}
      end)

    map(state, pairs)
  end

  # A function, a process id or an odd bitstring that a macro put into the code.
  def literal(state, _), do: unknown(state, "a literal of an unusual kind")

  defp literals(state, terms), do: Enum.map_reduce(terms, state, &literal(&2, &1))

  @doc "The value of an atom. Atoms are numbered as they appear."
  @spec atom(t(), atom()) :: {Value.t(), t()}
  def atom(state, atom), do: literal(state, atom)

  defp atom_number(state, atom) do
    case state.atoms do
      %{^atom => number} ->
        {number, state}

      atoms ->
        number = map_size(atoms)
        {number, %{state | atoms: Map.put(atoms, atom, number)}}
    end
  end

  # Literals get negative numbers, different for different content.
  defp literal_number(state, kind, term) do
    key = {kind, :erlang.term_to_binary(term)}

    case state.literals do
      %{^key => number} ->
        {number, state}

      literals ->
        number = -(map_size(literals) + 1)
        {number, %{state | literals: Map.put(literals, key, number)}}
    end
  end

  @doc "A number that stands for a key. Different keys have different numbers."
  @spec label(t(), term()) :: {Term.t(), t()}
  def label(state, key) do
    {number, state} = literal_number(state, :label, key)
    {{:I, [number]}, state}
  end

  @doc "The value `true` if the condition holds, and otherwise `false`."
  @spec boolean(t(), Term.t()) :: {Value.t(), t()}
  def boolean(state, condition) when is_boolean(condition), do: literal(state, condition)

  def boolean(state, condition) do
    {condition, state} = name(state, condition, :Bool)
    {Value.new({:ite, [condition, {:A, [1]}, {:A, [0]}]}, {:boolean, condition}), state}
  end

  # -- Building values --------------------------------------------------------------------------

  @doc "The list `[head | tail]`."
  @spec cons(t(), Value.t(), Value.t()) :: {Value.t(), t()}
  def cons(state, head, tail) do
    name_value(state, Value.new({:C, [head.term, tail.term]}, {:cons, head, tail}))
  end

  @doc "A list with these elements and this tail."
  @spec list(t(), [Value.t()], Value.t() | nil) :: {Value.t(), t()}
  def list(state, elements, tail \\ nil) do
    tail = tail || Value.new(:N, {:literal, []})

    elements
    |> Enum.reverse()
    |> Enum.reduce({tail, state}, fn element, {list, state} -> cons(state, element, list) end)
  end

  @doc "A tuple with these elements."
  @spec tuple(t(), [Value.t()]) :: {Value.t(), t()}
  def tuple(state, values) do
    elements = List.foldr(values, :TN, fn value, rest -> {:TC, [value.term, rest]} end)
    name_value(state, Value.new({:T, [elements]}, {:tuple, values}))
  end

  @doc "A map with these pairs. A later pair replaces an earlier one with the same key."
  @spec map(t(), [{Value.t(), Value.t()}]) :: {Value.t(), t()}
  def map(state, pairs) do
    array =
      Enum.reduce(pairs, :nomap, fn {key, value}, array ->
        {:store, [array, key.term, {:some, [value.term]}]}
      end)

    known = if literal_keys?(pairs), do: {:map, put_pairs(%{}, pairs)}
    map_from_array(state, array, known)
  end

  @doc """
  A binary made by joining binaries.

  Joined parts are kept apart, so `a <> (b <> c)` and `(a <> b) <> c` become the same text.
  """
  @spec text(t(), [Value.t()]) :: {Value.t(), t()}
  def text(state, parts) do
    case parts |> Enum.flat_map(&text_parts/1) |> join_literals() do
      [] ->
        literal(state, "")

      [%Value{} = part] ->
        {part, state}

      [literal] when is_binary(literal) ->
        literal(state, literal)

      parts ->
        {parts, state} = Enum.map_reduce(parts, state, &text_part/2)
        {number, state} = apply_unknown(state, :text, :Int, Enum.map(parts, & &1.term))
        sizes = Enum.map(parts, &{:blen, [Term.field(:b, &1.term)]})
        binaries = Enum.map(parts, &Value.is(:B, &1))
        size = {:=, [{:blen, [number]}, {:+, sizes}]}
        state = fact(state, {:"=>", [Term.all(binaries), size]})
        {Value.new({:B, [number]}, {:text, parts}), state}
    end
  end

  defp text_parts(%Value{known: {:text, parts}}), do: Enum.flat_map(parts, &text_parts/1)
  defp text_parts(%Value{known: {:literal, ""}}), do: []
  defp text_parts(%Value{known: {:literal, literal}}) when is_binary(literal), do: [literal]
  defp text_parts(part), do: [part]

  defp join_literals([a, b | rest]) when is_binary(a) and is_binary(b),
    do: join_literals([a <> b | rest])

  defp join_literals([part | rest]), do: [part | join_literals(rest)]
  defp join_literals([]), do: []

  defp text_part(literal, state) when is_binary(literal), do: literal(state, literal)
  defp text_part(value, state), do: {value, state}

  @doc "The map `map` with these pairs written into it."
  @spec put(t(), Value.t(), [{Value.t(), Value.t()}]) :: {Value.t(), t()}
  def put(state, map, pairs) do
    array =
      Enum.reduce(pairs, content(map), fn {key, value}, array ->
        {:store, [array, key.term, {:some, [value.term]}]}
      end)

    map_from_array(state, array, if(literal_keys?(pairs), do: changed(map, pairs)))
  end

  @doc "The map `map` without a key."
  @spec delete(t(), Value.t(), Value.t()) :: {Value.t(), t()}
  def delete(state, map, key) do
    known =
      with {:map, fields} <- fields(map), {:literal, key} <- key.known do
        {:map, Map.delete(fields, key)}
      else
        _ -> nil
      end

    map_from_array(state, {:store, [content(map), key.term, :none]}, known)
  end

  defp changed(%{known: {:map, fields}}, pairs), do: {:map, put_pairs(fields, pairs)}

  defp changed(%{known: {:changed, map, fields}}, pairs),
    do: {:changed, map, put_pairs(fields, pairs)}

  defp changed(map, pairs), do: {:changed, map, put_pairs(%{}, pairs)}

  defp fields(%Value{known: {:map, fields}}), do: {:map, fields}
  defp fields(_), do: nil

  defp literal_keys?(pairs),
    do: Enum.all?(pairs, fn {key, _} -> match?({:literal, _}, key.known) end)

  defp put_pairs(fields, pairs) do
    Enum.reduce(pairs, fields, fn {%{known: {:literal, key}}, value}, fields ->
      Map.put(fields, key, value)
    end)
  end

  # `mk` numbers map contents and `cont` goes back, so equal contents are equal maps.
  defp map_from_array(state, array, known) do
    {array, state} = name(state, array, :Array)
    symbol = {:x, state.next}
    state = %{state | next: state.next + 1}
    state = add(state, {:define, symbol, :V, {:M, [{:mk, [array]}]}})
    state = fact(state, {:=, [{:cont, [{:mk, [array]}]}, array]}, symbol)
    {Value.new(symbol, known), state}
  end

  @doc "The content of a map, as an array from keys to optional values."
  @spec content(Value.t()) :: Term.t()
  def content(map), do: {:cont, [Term.field(:m, map.term)]}

  @doc """
  Looks up a key in a map: whether it is there, and its value if it is.

  The value has no meaning when the key is not there.
  """
  @spec lookup(t(), Value.t(), Value.t()) :: {Term.t(), Value.t(), t()}
  def lookup(state, %Value{known: {:map, fields}}, %Value{known: {:literal, key}}) do
    case fields do
      %{^key => value} -> {true, value, state}
      _ -> {false, nothing(), state}
    end
  end

  def lookup(state, %Value{known: {:changed, map, fields}}, %Value{known: {:literal, name}} = key) do
    case fields do
      %{^name => value} -> {true, value, state}
      _ -> lookup(state, map, key)
    end
  end

  def lookup(state, map, key) do
    state = note_key(state, key)
    {entry, state} = name(state, {:select, [content(map), key.term]}, :Entry)
    present = Term.is(:some, entry)
    value = Value.new(Term.field(:val, entry))

    case map.known do
      {:map_of, type} -> Types.field(state, type, key, present, value)
      _ -> {present, value, state}
    end
  end

  @doc """
  States that the empty map does not have a key.

  Said for each key that is looked at. A constant array would say it once, but is outside the engine's
  strictest mode.
  """
  @spec note_key(t(), Value.t()) :: t()
  def note_key(state, key), do: fact(state, {:=, [{:select, [:nomap, key.term]}, :none]}, :maps)

  @doc "States that only the empty binary has the length 0, when a value is compared with it."
  @spec note_empty(t(), Value.t(), Value.t()) :: t()
  def note_empty(state, %Value{known: nil} = value, %Value{known: {:literal, ""}} = empty) do
    length = {:=, [{:blen, [Term.field(:b, value.term)]}, 0]}
    same = Value.same(value, empty)
    fact(state, Term.any([Term.negate(Value.is(:B, value)), Term.negate(length), same]))
  end

  def note_empty(state, _, _), do: state

  @doc "States that equal contents mean equal maps, for a map that came from outside."
  @spec note_map(t(), Value.t()) :: t()
  def note_map(state, %Value{known: {:map_of, _}} = value),
    do: note_map(state, %{value | known: nil})

  def note_map(state, %Value{known: known}) when known != nil, do: state

  def note_map(state, value) do
    number = Term.field(:m, value.term)
    same = {:=, [{:mk, [{:cont, [number]}]}, number]}
    fact(state, {:"=>", [Term.is(:M, value.term), same]}, :maps)
  end

  # -- What is not understood --------------------------------------------------------------------

  @doc "A value that stands where nothing sensible can: the result of something that always raises."
  @spec nothing() :: Value.t()
  def nothing, do: Value.new(:N, {:literal, []})

  @doc "Remembers a call of a pure function that was not followed: its arguments, and the condition that it does not return."
  @spec note_call(t(), Program.function_id(), [Value.t()], Term.t()) :: t()
  def note_call(state, function, arguments, raises) do
    note_calls(state, [%{function: function, arguments: arguments, raises: raises}])
  end

  @doc "Adds such calls to those that the state remembers already."
  @spec note_calls(t(), [map()]) :: t()
  def note_calls(state, calls),
    do: %{state | calls: Enum.uniq_by(calls ++ state.calls, &call_key/1)}

  # Not the whole values. What is known about one can hold others many times over, and all of it would be walked through.
  defp call_key(call), do: {call.function, Enum.map(call.arguments, & &1.term), call.raises}

  @doc """
  Remembers that two values can be the same. This is a hint where to look for a use of a fact, see `Sequent.Facts`. Nothing
  is concluded from it.
  """
  @spec note_same(t(), Value.t(), Value.t()) :: t()
  def note_same(%{settings: %{equations: false}} = state, _, _), do: state

  def note_same(state, a, %Value{known: {:either, _, yes, no}}),
    do: state |> note_same(a, yes) |> note_same(a, no)

  def note_same(state, a, b) do
    same =
      if a.term == b.term,
        do: state.equations.same,
        else: state.equations.same |> beside(a.term, b) |> beside(b.term, a)

    put_in(state.equations.same, same)
  end

  defp beside(same, term, value) do
    Map.update(same, term, [value], fn values ->
      if Enum.any?(values, &(&1.term == value.term)), do: values, else: [value | values]
    end)
  end

  @doc "A value that can be anything, and the reason why."
  @spec unknown(t(), term()) :: {Value.t(), t()}
  def unknown(state, what) do
    {symbol, state} = state |> note_unknown(what) |> fresh(:V)
    {Value.new(symbol), state}
  end

  @doc "A condition that can go either way, and the reason why."
  @spec unknown_condition(t(), term()) :: {Term.t(), t()}
  def unknown_condition(state, what), do: state |> note_unknown(what) |> fresh(:Bool)

  @doc "Remembers a part of the program that was not understood."
  @spec note_unknown(t(), term()) :: t()
  def note_unknown(state, what) do
    unknown = %{what: what, at: position(state)}
    if unknown in state.unknowns, do: state, else: %{state | unknowns: [unknown | state.unknowns]}
  end

  @doc """
  What something unknown but repeatable gives for these values: a value, and whether it returns at all.

  Equal values get equal answers.
  """
  @spec answer(t(), term(), [Value.t()]) :: {Value.t(), Term.t(), t()}
  def answer(state, key, values) do
    terms = Enum.map(values, & &1.term)
    {value, state} = apply_unknown(state, {:value, key}, :V, terms)
    {raises, state} = apply_unknown(state, {:raises, key}, :Bool, terms)
    {value, state} = name(state, value, :V)
    {raises, state} = name(state, raises, :Bool)
    {Value.new(value), raises, state}
  end

  @doc """
  What a function gives that returns something new each time, such as a compiled expression.

  Whether it returns depends on the arguments alone. The value also depends on how many of its kind were made before in this version.
  So two of them are never known to be equal in one version. The first one of the old version and the first one of the new version
  are, because nobody could tell if they had been swapped.

  The last argument stands for what the value does. It is what `alike/2` gives, and equal arguments make it equal.
  """
  @spec new_thing(t(), term(), [Value.t()]) :: {Value.t(), Term.t(), t()}
  def new_thing(state, key, values) do
    terms = Enum.map(values, & &1.term)

    # Two terms can be equal although they are written in different ways. So the arguments must not take part in the count.
    {number, state} = next_number(state, {:new, key})
    {value, state} = apply_unknown(state, {:new, key, number}, :V, terms)
    {raises, state} = apply_unknown(state, {:raises, key}, :Bool, terms)
    {value, state} = name(state, value, :V)
    {raises, state} = name(state, raises, :Bool)
    {alike, state} = apply_unknown(state, {:value, key}, :V, terms)
    {Value.new(value), raises, put_in(state.equations.alike[value], alike)}
  end

  @doc """
  Something new that is made from a value which stands in the code. `written` is that value, and `term` the same for the engine.

  Two of these can only be equal if the same value was written. So here each value is counted on its own, and an edit of one
  expression leaves the others as they were.
  """
  @spec new_literal(t(), term(), Term.t()) :: {Term.t(), t()}
  def new_literal(state, written, term) do
    {number, state} = next_number(state, {:new, :literal, written})
    {alike, state} = apply_unknown(state, {:value, :literal}, :V, [term])
    {term, state} = apply_unknown(state, {:new, :literal, number}, :V, [term])
    {term, put_in(state.equations.alike[term], alike)}
  end

  defp next_number(state, key) do
    count = map_size(Map.get(state.closures, {state.side, key}, %{}))
    place_number(state, key, count)
  end

  @doc """
  The same value, or one that does the same and is equal wherever two of them do the same. Only for a function that cannot tell the
  difference.
  """
  @spec alike(t(), Value.t()) :: {Value.t(), t()}
  def alike(%{equations: %{alike: alike}} = state, value) do
    case value do
      %Value{term: term} when is_map_key(alike, term) ->
        {%{value | term: alike[term]}, state}

      %Value{known: {:map, %{re_pattern: %Value{term: term}} = fields}}
      when is_map_key(alike, term) ->
        {pairs, state} =
          Enum.map_reduce(fields, state, fn {name, field}, state ->
            {key, state} = literal(state, name)
            {field, state} = alike(state, field)
            {{key, field}, state}
          end)

        map(state, pairs)

      _ ->
        {value, state}
    end
  end

  @doc """
  Asks the outside world something: a call with effects, or one that cannot be followed.

  It can return anything, or not return. When two versions are compared, the world gives the same answer if the
  same things were asked before, and the same is asked now.
  """
  @spec effect(t(), term(), [Value.t()]) :: {Value.t(), Term.t(), t()}
  def effect(%__MODULE__{settings: %{repeatable: false}} = state, _, _) do
    {value, state} = fresh(state, :V)
    {raises, state} = fresh(state, :Bool)
    {Value.new(value), raises, state}
  end

  def effect(state, key, arguments) do
    {label, state} = label(state, key)
    call = List.foldr([label | Enum.map(arguments, & &1.term)], :TN, &{:TC, [&1, &2]})
    {history, state} = name(state, {:C, [{:T, [call]}, state.history]}, :V)
    {value, state} = apply_unknown(state, :world_answers, :V, [history])
    {raises, state} = apply_unknown(state, :world_raises, :Bool, [history])

    # After a raise nothing is asked any more.
    earlier = Term.any([state.before, state.raised])
    {history, state} = name(state, Term.if_then(earlier, state.history, history), :V)
    {Value.new(value), raises, %{state | history: history}}
  end

  # -- Functions as values -----------------------------------------------------------------------

  @doc """
  A function that the program makes at some place.

  In the VM, two functions are equal only if they were made at the same place from the same values. Functions
  with equal text from two places are therefore told apart. When two versions are compared, the first place with
  some text in one version is matched with the first such place in the other, because they behave the same.
  """
  @spec function(t(), term(), term(), [Value.t()], Value.function_value(), arity()) ::
          {Value.t(), t()}
  def function(state, text, place, taken, function, arity) do
    {number, state} = place_number(state, text, place)
    key = {:made, text, number}
    {identity, state} = apply_unknown(state, key, :Int, Enum.map(taken, & &1.term))
    state = fact(state, {:=, [{:kind, [identity]}, 2]})
    value = Value.new({:O, [identity]}, {:function, function})
    {value, %{state | made: [{state.side, value, arity} | state.made]}}
  end

  defp place_number(state, text, place) do
    places = Map.get(state.closures, {state.side, text}, %{})
    places = Map.put_new(places, place, map_size(places))
    {places[place], %{state | closures: Map.put(state.closures, {state.side, text}, places)}}
  end

  # -- Raising and branching ---------------------------------------------------------------------

  @doc "From here on, something has raised if the condition holds."
  @spec raise_if(t(), Term.t(), term()) :: t()
  def raise_if(state, cause, reason), do: raise_if(state, cause, reason, nil)

  defp raise_if(state, false, _, _), do: state

  # `inside` is a site that was found while something was read apart. It keeps its place.
  defp raise_if(state, cause, reason, inside) do
    {condition, state} = name(state, cause, :Bool)
    earlier = Term.any([state.before, state.raised])

    site = %{
      when: Term.all([Term.negate(earlier), condition | path(state)]),
      reason: reason,
      at: if(inside, do: inside.at, else: position(state)),
      cause: cause,
      written_in: if(inside, do: inside.written_in, else: state.module)
    }

    {raised, state} = name(state, Term.any([state.raised, condition]), :Bool)
    sites = if site.when == false, do: state.sites, else: [site | state.sites]
    %{state | raised: raised, sites: sites}
  end

  @doc """
  A site that `sites_apart/2` found counts here as well, under one more condition.
  """
  @spec raise_inside(t(), site(), Term.t()) :: t()
  def raise_inside(state, site, condition),
    do: raise_if(state, Term.all([condition, site.when]), site.reason, site)

  @doc "Is this about something that was not understood? It may raise, and it may just as well run forever."
  @spec unknown_reason?(term()) :: boolean()
  def unknown_reason?({kind, _}), do: kind in [:unknown, :unknown_call]
  def unknown_reason?(_), do: false

  @doc """
  Is this a call that breaks the `@requires` of what it calls?

  Nothing is raised there when the program runs. Everything after such a call is outside of what was agreed, so the claim
  fails at this place, and no `rescue` can make up for it.
  """
  @spec broken_contract?(term()) :: boolean()
  def broken_contract?({:callee_requires, _}), do: true
  def broken_contract?(_), do: false

  @doc """
  The condition that something unknown runs forever, given the condition that it does not return.

  The same call with equal arguments gives the same condition.
  """
  @spec endless(t(), Term.t()) :: {Term.t(), t()}
  def endless(state, cause) do
    named = Enum.find_value(state.items, &(match?({:define, ^cause, _, _}, &1) and elem(&1, 3)))

    case named || cause do
      {{:f, _} = symbol, arguments} -> apply_unknown(state, {:endless, symbol}, :Bool, arguments)
      other -> apply_unknown(state, {:endless, other}, :Bool, [])
    end
  end

  @doc "What goes wrong at a site, without the values that belong to one check."
  @spec plain_reason(term()) :: term()
  def plain_reason({kind, _}) when kind in [:raise, :throw, :exit], do: kind
  def plain_reason({:not_handled, _, _}), do: :not_handled
  def plain_reason(reason), do: reason

  @doc "What a proof takes for granted about values that were walked, and about functions that were replaced by a model."
  @spec walked(t()) :: [Sequent.Answer.assumption()]
  def walked(state) do
    Enum.sort(
      for {what, at} <- state.walks do
        case what do
          {:model, _, _} -> what
          function -> {:walk, function, at}
        end
      end
    )
  end

  @doc "Notes what clauses are about to be tried with, if that was asked for with the setting `:looks`."
  @spec look(t(), :case | :with, Value.t()) :: t()
  def look(%{settings: %{looks: false}} = state, _, _), do: state

  def look(state, form, value) do
    look = %{
      module: state.module,
      at: {form, state.line},
      when: Term.all([Term.negate(Term.any([state.before, state.raised])) | path(state)]),
      value: value
    }

    update_in(state.equations.looks, &[look | &1])
  end

  @doc """
  Reads both branches of a decision and joins them.

  A branch that cannot be taken is not read. Variables that are bound inside a branch are gone afterwards.
  """
  @spec branch(t(), Term.t(), (t() -> {Value.t(), t()}), (t() -> {Value.t(), t()})) ::
          {Value.t(), t()}
  def branch(state, true, yes, _), do: scoped(state, yes)
  def branch(state, false, _, no), do: scoped(state, no)

  def branch(state, written, yes, no) do
    {condition, state} = name(state, written, :Bool)
    {before, state} = name(state, Term.any([state.before, state.raised]), :Bool)
    {value1, after1} = in_branch(state, state, {condition, written}, before, yes)
    otherwise = {Term.negate(condition), Term.negate(written)}
    {value2, after2} = in_branch(after1, state, otherwise, before, no)
    {value, joined} = either(after2, condition, {value1, after1.raised}, {value2, after2.raised})

    {raised, joined} = name(joined, Term.if_then(condition, after1.raised, after2.raised), :Bool)
    {raised, joined} = name(joined, Term.any([state.raised, raised]), :Bool)
    {history, joined} = name(joined, Term.if_then(condition, after1.history, after2.history), :V)
    {value, restore(%{joined | raised: raised, history: history}, state)}
  end

  @doc """
  Reads something as if it stood alone, and as if the program did not do it.

  Gives the value and the condition that it does not return. This is only right for something pure. When the result is used
  only under some condition, that can be told, and is then known while it is read.
  """
  @spec apart(t(), (t() -> {result, t()}), Term.t()) :: {result, Term.t(), t()}
        when result: term()
  def apart(state, fun, condition \\ true) do
    path = if condition == true, do: [], else: [{condition, condition}]
    {value, inner} = fun.(%{state | raised: false, before: false, path: path})

    {value, inner.raised,
     %{
       restore(inner, state)
       | raised: state.raised,
         sites: state.sites,
         history: state.history
     }}
  end

  @doc """
  Reads something like `apart/2`, for any moment and not for now. So it can have effects.

  What was asked of the outside world before is unknown then, and so is what it says.
  """
  @spec at_any_time(t(), (t() -> {result, t()})) :: {result, Term.t(), t()} when result: term()
  def at_any_time(state, fun) do
    {history, inner} = fresh(state, :V)
    {value, raised, inner} = apart(%{inner | history: history}, fun)
    {value, raised, %{inner | history: state.history}}
  end

  @doc "Reads something like `apart/2`, also when it has effects, and gives the places at which it can go wrong."
  @spec sites_apart(t(), (t() -> {Value.t(), t()})) :: {[site()], t()}
  def sites_apart(state, fun) do
    {sites, _, read} =
      apart(%{state | sites: []}, fn inner ->
        {_, inner} = fun.(inner)
        {inner.sites, inner}
      end)

    {sites, %{read | sites: state.sites}}
  end

  @doc "Reads something whose variables are gone afterwards."
  @spec scoped(t(), (t() -> {Value.t(), t()})) :: {Value.t(), t()}
  def scoped(state, fun) do
    {value, inner} = fun.(state)
    {value, %{inner | env: state.env}}
  end

  # `state` has the names and facts so far, `outer` the point where the decision was made.
  defp in_branch(state, outer, condition, before, fun) do
    fun.(%{
      restore(state, outer)
      | path: [condition | outer.path],
        before: before,
        raised: false,
        history: outer.history
    })
  end

  defp restore(inner, outer) do
    %{inner | env: outer.env, path: outer.path, before: outer.before, line: outer.line}
  end

  # The value of a branch that always raises does not matter.
  defp either(state, _, {_, true}, {value, _}), do: {value, state}
  defp either(state, _, {value, _}, {_, true}), do: {value, state}
  defp either(state, condition, {yes, _}, {no, _}), do: choose(state, condition, yes, no)

  @doc "The first value if the condition holds, and otherwise the second."
  @spec choose(t(), Term.t(), Value.t(), Value.t()) :: {Value.t(), t()}
  def choose(state, true, yes, _), do: {yes, state}
  def choose(state, false, _, no), do: {no, state}

  def choose(state, condition, yes, no) do
    case {Value.condition(yes), Value.condition(no)} do
      {left, right} when left != nil and right != nil ->
        boolean(state, Term.if_then(condition, left, right))

      _ ->
        term = Term.if_then(condition, yes.term, no.term)
        name_value(state, Value.new(term, known_either(condition, yes, no)))
    end
  end

  defp known_either(_, same, same), do: same.known

  defp known_either(condition, yes, no) do
    if yes.known != nil or no.known != nil, do: {:either, condition, yes, no}
  end
end
