defmodule Sequent.Types.Form do
  @moduledoc """
  Normalises typespecs for symbolic checks, runtime membership tests and input generation.

  Types are written in many ways: built-in names, aliases, types of other modules, unions, bounds after `when`. Here
  they all become one of a few forms. Three readers share it: conditions for the engine (`Sequent.Types`), a check of
  real values (`Sequent.Types.Member`), and random inputs (`Sequent.Generate`).

  A type is read one level at a time, because it can refer to itself. The parts of a form are types with their
  scope, which `of/2` takes again.

  | Form | Values |
  |------|--------|
  | `:any`, `:none` | everything, nothing |
  | `{:literal, term}` | an atom, an integer or `[]` |
  | `{:integer, low, high}` | integers between two limits; `nil` is no limit |
  | `:atom`, `:float`, `:pid`, `:reference`, `:port` | |
  | `{:bits, base, unit}` | bitstrings of `base + n * unit` bits, as in `<<_::base, _::_*unit>>` |
  | `{:list, element, nonempty?}` | proper lists |
  | `{:cell, head, tail}` | `[head \| tail]`, where the tail can be anything that has its type |
  | `:tuple`, `{:tuple, elements}` | |
  | `:map`, `{:map, named, others}` | `named` has literal keys, `others` has types for keys |
  | `:struct` | a map with an atom under `:__struct__` |
  | `{:function, arguments, result}` | the types of the arguments, and of what comes back; both can be `nil` |
  | `{:union, types}` | |
  | `{:partly, type, wider, narrower}` | not understood; it lies between two types that are |
  | the same with `Enumerable.t()` | what the functions of `Enum` can go through; see `named?/2` |
  | `{:made, how, collection, function}` | not from a `@spec`: what a function returns for each element of a collection, the elements of the lists that it returns, or the elements for which it is true or not |
  """

  alias Sequent.Program
  alias Sequent.Reader

  @typedoc "A type in Erlang's abstract format, as it is stored in a `.beam` file."
  @type type :: tuple()

  @typedoc "Where a type was written: names in it are looked up there."
  @type scope :: %{side: Program.side(), module: module() | nil, variables: map()}

  @typedoc "A type that can be read. Tests write forms directly."
  @type typed :: {type(), scope()} | {:form, t()}

  @type field :: {key :: term(), typed(), :required | :optional}

  @type t ::
          :any
          | :none
          | {:literal, atom() | integer() | []}
          | {:integer, integer() | nil, integer() | nil}
          | :atom
          | :float
          | :pid
          | :reference
          | :port
          | {:bits, non_neg_integer(), non_neg_integer()}
          | {:list, typed(), boolean()}
          | {:cell, typed(), typed()}
          | :tuple
          | {:tuple, [typed()]}
          | :map
          | {:map, [field()], [{typed(), typed()}]}
          | :struct
          | {:function, [typed()] | nil, typed() | nil}
          | {:union, [typed()]}
          | {:partly, type(), typed(), typed()}
          | {:made, :each | :joined | :kept | :left, collection :: Sequent.Value.t(),
             function :: Sequent.Value.t()}

  # Aliases that lead only to other aliases stop here.
  @longest_chain 50

  @binary {:bits, 0, 8}

  # Bytes, binaries and further such lists. One may end in a binary. They mean the same everywhere, so they have no scope of their own.
  @iolist {{:type, 0, :iolist, []}, %{side: :new, module: nil, variables: %{}}}
  @io_element {:form, {:union, [{:form, {:integer, 0, 255}}, {:form, @binary}, @iolist]}}
  @io_rest {:form, {:union, [@iolist, {:form, @binary}]}}
  @io_list [{:form, {:list, @io_element, false}}, {:form, {:cell, @io_element, @io_rest}}]
  @iolist_form {:union, @io_list}
  @iodata_form {:union, [{:form, @binary} | @io_list]}
  @enumerable {:remote_type, 0, [{:atom, 0, Enumerable}, {:atom, 0, :t}, []]}
  @plain %{
    any: :any,
    term: :any,
    dynamic: :any,
    none: :none,
    no_return: :none,
    integer: {:integer, nil, nil},
    non_neg_integer: {:integer, 0, nil},
    pos_integer: {:integer, 1, nil},
    neg_integer: {:integer, nil, -1},
    byte: {:integer, 0, 255},
    arity: {:integer, 0, 255},
    char: {:integer, 0, 0x10FFFF},
    atom: :atom,
    module: :atom,
    node: :atom,
    float: :float,
    pid: :pid,
    reference: :reference,
    port: :port,
    binary: @binary,
    bitstring: {:bits, 0, 1},
    nonempty_binary: {:bits, 8, 8},
    nonempty_bitstring: {:bits, 1, 1},
    nil: {:literal, []},
    tuple: :tuple,
    map: :map,
    fun: {:function, nil, nil},
    function: {:function, nil, nil}
  }

  @doc """
  The scope of a signature: its module, and the bounds of its `when` variables. A bound can also be a type that was written
  elsewhere, see `Sequent.Types.Generic`.
  """
  @spec scope(Program.side(), module() | nil, %{atom() => type() | {:instance, typed()}}) ::
          scope()
  def scope(side, module, bounds \\ %{}) do
    outer = %{side: side, module: module, variables: %{}}
    # A bound can mention other variables. One level of that is followed.
    inner = %{outer | variables: Map.new(bounds, &bound(&1, outer))}
    %{outer | variables: Map.new(bounds, &bound(&1, inner))}
  end

  defp bound({name, {:instance, typed}}, _), do: {name, typed}
  defp bound({name, type}, scope), do: {name, {type, scope}}

  @doc """
  Reads one level of a type.

      iex> program = Sequent.Program.new()
      iex> [{[_, _], result, bounds}] = Sequent.Program.signatures(program, {:new, Integer, :digits, 2})
      iex> scope = Sequent.Types.Form.scope(:new, Integer, bounds)
      iex> {:list, element, true} = Sequent.Types.Form.of(program, {result, scope})
      iex> Sequent.Types.Form.of(program, element)
      {:integer, nil, nil}
  """
  @spec of(Program.t(), typed()) :: t()
  def of(program, typed), do: read(program, typed, 0)

  defp read(_, {:form, form}, _), do: form
  defp read(_, {type, _}, depth) when depth > @longest_chain, do: unknown(type)

  defp read(program, {{:ann_type, _, [_, type]}, scope}, depth),
    do: read(program, {type, scope}, depth + 1)

  defp read(program, {{:var, _, name}, scope}, depth),
    do: variable(program, scope.variables[name], depth)

  defp read(_, {{:atom, _, atom}, _}, _), do: {:literal, atom}

  defp read(_, {{kind, _, _} = type, _}, _) when kind in [:integer, :char],
    do: {:literal, number(type)}

  defp read(_, {type, _}, _) when elem(type, 0) == :op, do: {:literal, number(type)}

  defp read(_, {{:type, _, name, arguments} = type, scope}, _),
    do: built_in(type, name, arguments, scope)

  defp read(program, {{:user_type, _, name, arguments} = type, scope}, depth),
    do: named(program, {type, scope}, {scope.side, scope.module, name}, arguments, depth)

  defp read(
         program,
         {{:remote_type, _, [{:atom, _, module}, {:atom, _, name}, arguments]} = type, scope},
         depth
       ),
       do: remote(program, {type, scope}, {module, name}, arguments, depth)

  defp read(_, {type, _}, _), do: unknown(type)

  # `when a: var` says nothing about `a`.
  defp variable(_, nil, _), do: :any
  defp variable(program, bound, depth), do: read(program, bound, depth + 1)

  defp unknown(type), do: {:partly, type, {:form, :any}, {:form, :none}}

  defp number({:integer, _, number}), do: number
  defp number({:char, _, number}), do: number
  defp number({:op, _, :-, number}), do: -number(number)
  defp number({:op, _, :+, number}), do: number(number)
  defp number({:op, _, :-, a, b}), do: number(a) - number(b)
  defp number({:op, _, :+, a, b}), do: number(a) + number(b)
  defp number({:op, _, :*, a, b}), do: number(a) * number(b)
  defp number({:op, _, :bsl, a, b}), do: Bitwise.bsl(number(a), number(b))
  defp number({:op, _, :div, a, b}), do: div(number(a), number(b))
  defp number({:op, _, :rem, a, b}), do: rem(number(a), number(b))

  # -- Telling types apart -----------------------------------------------------------------------

  # Below this depth a type is known by how it was written.
  @deepest_key 3

  @doc """
  Something that is equal for equal types, wherever they were written. Two spellings of one type can have different keys.

      iex> program = Sequent.Program.new()
      iex> typed = fn line -> {{:type, line, :list, [{:type, line, :integer, []}]}, Sequent.Types.Form.scope(:new, A)} end
      iex> Sequent.Types.Form.key(program, typed.(1)) == Sequent.Types.Form.key(program, typed.(2))
      true
  """
  @spec key(Program.t(), typed()) :: term()
  def key(program, typed), do: key(program, typed, 0)

  defp key(program, typed, depth) when depth > @deepest_key, do: plain(program, typed)

  defp key(program, typed, depth) do
    case form_key(of(program, typed), &key(program, &1, depth + 1)) do
      nil -> plain(program, typed)
      key -> key
    end
  end

  defp form_key({:partly, @enumerable, _, _}, _), do: @enumerable
  defp form_key(@iolist_form, _), do: :iolist
  defp form_key(@iodata_form, _), do: :iodata
  defp form_key({:list, element, nonempty?}, inner), do: {:list, inner.(element), nonempty?}
  defp form_key({:cell, head, tail}, inner), do: {:cell, inner.(head), inner.(tail)}

  defp form_key({kind, types}, inner) when kind in [:tuple, :union],
    do: {kind, Enum.map(types, inner)}

  defp form_key({:function, [_ | _] = types, result}, inner),
    do: {:function, Enum.map(types, inner), result && inner.(result)}

  defp form_key(form, _) when is_atom(form) or elem(form, 0) in [:literal, :integer, :bits],
    do: {:form, form}

  defp form_key(_, _), do: nil

  # A type without its lines. A form has none, and must stay as it is: `{:integer, 0, nil}` is a form with a limit, and not
  # the number `nil` in line 0.
  defp plain(_, {:form, _} = typed), do: typed

  # Only the variables count that the type mentions. A scope holds many others, and those hold further scopes.
  defp plain(program, {type, %{side: side, module: module, variables: variables}}) do
    bound =
      for name <- type |> variables_in([]) |> Enum.uniq() |> Enum.sort(),
          is_map_key(variables, name),
          do: {name, plain(program, meaning(variables[name]))}

    {Reader.without_positions(type), {Program.side_of(program, side, module), module, bound}}
  end

  # A variable that stands for another variable means what that one means.
  defp meaning({{:var, _, name}, %{variables: variables}}) when is_map_key(variables, name),
    do: meaning(variables[name])

  defp meaning(typed), do: typed

  @doc """
  The same type, written in the shortest way: without lines, without variables that only stand for another type, and with no
  more in its scope than it mentions. Two types that come from the same place are then equal terms.
  """
  @spec shortest(typed()) :: typed()
  def shortest({:form, _} = typed), do: typed

  def shortest({{:var, _, name}, %{variables: variables}}) when is_map_key(variables, name),
    do: shortest(variables[name])

  def shortest({type, %{variables: variables} = scope}) do
    used = for name <- variables_in(type, []), is_map_key(variables, name), uniq: true, do: name

    {Reader.without_positions(type),
     %{scope | variables: Map.new(used, &{&1, shortest(variables[&1])})}}
  end

  defp variables_in({:var, _, name}, found), do: [name | found]

  defp variables_in(type, found) when is_tuple(type),
    do: type |> Tuple.to_list() |> variables_in(found)

  defp variables_in(types, found) when is_list(types),
    do: Enum.reduce(types, found, &variables_in/2)

  defp variables_in(_, found), do: found

  @doc "Does the type contain itself, as a tree does? A list does not count."
  @spec recursive?(Program.t(), typed()) :: boolean()
  def recursive?(_, {:form, form}) when is_atom(form), do: false

  def recursive?(program, typed) do
    key = plain(program, typed)

    Program.remember(program, {:recursive_type, key}, fn ->
      reaches?(program, parts(program, typed), key, [])
    end)
  end

  @doc """
  Is this a type that needs a name, because no condition can say all of it?

  That goes for a type that contains itself, for a function that promises something about its result, and for `Enumerable.t()`. By
  the letter that last one is `term()`, but the functions of `Enum` keep their `@spec` only for what they can go through:
  `Enum.drop([1 | 2], 1)` is `2` and no list. A proper list or a map is fine. For a stream it cannot be seen, so there it only
  counts if a `@spec` says it.
  """
  @spec named?(Program.t(), typed()) :: boolean()
  def named?(program, typed),
    do: enumerable?(program, typed) or promising?(program, typed) or recursive?(program, typed)

  defp promising?(program, typed) do
    case of(program, typed) do
      {:function, _, result} when result != nil -> of(program, result) != :any
      _ -> false
    end
  end

  @doc """
  The same type, but of a function only the number of arguments counts.

  That is how the `@spec`s of the libraries are read: `Enum.sort/2` says that an order returns a boolean, and works with any other value.

      iex> alias Sequent.Types.Form
      iex> program = Sequent.Program.new()
      iex> integer = {:form, {:integer, nil, nil}}
      iex> Form.by_arity(program, {:form, {:function, [integer], integer}})
      {:form, {:function, [{:form, :any}], nil}}
      iex> Form.by_arity(program, integer)
      {:form, {:integer, nil, nil}}
  """
  @spec by_arity(Program.t(), typed()) :: typed()
  def by_arity(program, typed) do
    case of(program, typed) do
      {:function, types, _} ->
        {:form, {:function, types && Enum.map(types, fn _ -> {:form, :any} end), nil}}

      {:union, types} ->
        if Enum.any?(types, &match?({:function, _, _}, of(program, &1))),
          do: {:form, {:union, Enum.map(types, &by_arity(program, &1))}},
          else: typed

      _ ->
        typed
    end
  end

  @doc "Is this `Enumerable.t()`, or another name for it?"
  @spec enumerable?(Program.t(), typed()) :: boolean()
  def enumerable?(program, typed), do: match?({:partly, @enumerable, _, _}, of(program, typed))

  # So many types are looked at.
  @most_types 60

  defp reaches?(_, [], _, _), do: false

  defp reaches?(program, [typed | rest], key, seen) do
    this = plain(program, typed)

    cond do
      this == key -> true
      length(seen) > @most_types -> false
      this in seen -> reaches?(program, rest, key, seen)
      true -> reaches?(program, parts(program, typed) ++ rest, key, [this | seen])
    end
  end

  defp parts(program, typed) do
    case of(program, typed) do
      {:list, element, _} ->
        [element]

      {:cell, head, tail} ->
        [head, tail]

      {kind, types} when kind in [:tuple, :union] and is_list(types) ->
        types

      {:map, named, others} ->
        Enum.map(named, &elem(&1, 1)) ++ Enum.flat_map(others, &Tuple.to_list/1)

      {:function, types, result} ->
        List.wrap(types) ++ List.wrap(result)

      _ ->
        []
    end
  end

  # -- One type inside another -------------------------------------------------------------------

  # Two types can both refer to themselves. Below this depth the answer is "not known".
  @deepest_pair 12

  @doc """
  Does every value of the first type also have the second one?

  `false` means that this is not known.

      iex> alias Sequent.Types.Form
      iex> program = Sequent.Program.new()
      iex> small = {:form, {:list, {:form, {:integer, 0, 9}}, true}}
      iex> large = {:form, {:list, {:form, {:integer, 0, nil}}, false}}
      iex> {Form.within?(program, small, large), Form.within?(program, large, small)}
      {true, false}
  """
  @spec within?(Program.t(), typed(), typed()) :: boolean()
  def within?(program, small, large), do: within?(program, small, large, 0)

  defp within?(_, same, same, _), do: true
  defp within?(_, _, _, depth) when depth > @deepest_pair, do: false

  defp within?(program, small, large, depth) do
    inside? = &within?(program, &1, &2, depth + 1)

    case {of(program, small), of(program, large)} do
      {_, :any} -> true
      {:none, _} -> true
      {{:partly, @enumerable, _, _}, {:partly, @enumerable, _, _}} -> true
      {{:partly, _, wider, _}, _} -> inside?.(wider, large)
      {_, {:partly, _, _, narrower}} -> inside?.(small, narrower)
      {small_form, large_form} -> form_within?(small_form, large_form, inside?)
    end
  end

  defp form_within?(same, same, _), do: true

  defp form_within?({:union, types}, large, inside?),
    do: Enum.all?(types, &inside?.(&1, {:form, large}))

  defp form_within?(small, {:union, types}, inside?),
    do: Enum.any?(types, &inside?.({:form, small}, &1))

  defp form_within?({:literal, literal}, :atom, _), do: is_atom(literal)

  defp form_within?({:literal, literal}, {:integer, low, high}, _),
    do: is_integer(literal) and above?(literal, low) and below?(literal, high)

  defp form_within?({:literal, []}, {:list, _, nonempty?}, _), do: not nonempty?

  defp form_within?({:integer, low, high}, {:integer, lowest, highest}, _),
    do: above?(low, lowest) and below?(high, highest)

  defp form_within?({:bits, _, _}, {:bits, 0, 1}, _), do: true

  defp form_within?({:bits, base, unit}, {:bits, 0, 8}, _),
    do: rem(base, 8) == 0 and rem(unit, 8) == 0

  defp form_within?({:list, small, nonempty?}, {:list, large, needed?}, inside?),
    do: (nonempty? or not needed?) and inside?.(small, large)

  defp form_within?({:cell, head, tail}, {:cell, first, rest}, inside?),
    do: inside?.(head, first) and inside?.(tail, rest)

  defp form_within?({:tuple, _}, :tuple, _), do: true

  defp form_within?({:tuple, small}, {:tuple, large}, inside?),
    do:
      length(small) == length(large) and
        small |> Enum.zip(large) |> Enum.all?(fn {a, b} -> inside?.(a, b) end)

  defp form_within?({:map, _, _}, :map, _), do: true
  defp form_within?(:struct, :map, _), do: true

  # A map type says nothing about keys that it does not name, unless it also has types for keys.
  defp form_within?({:map, small, small_others}, {:map, large, large_others}, inside?) do
    more =
      for {key, type, _} <- small,
          not List.keymember?(large, key, 0),
          do: {{:form, {:literal, key}}, type}

    fits? = fn {key, type} ->
      Enum.any?(large_others, fn {k, t} -> inside?.(key, k) and inside?.(type, t) end)
    end

    Enum.all?(large, &field_within?(small, &1, inside?)) and
      (large_others == [] or (small_others != [] and Enum.all?(more ++ small_others, fits?)))
  end

  # What the second kind of function can be given, the first one has to take.
  defp form_within?({:function, types, result}, {:function, wanted, promised}, inside?) do
    any = {:form, :any}

    takes? =
      wanted == nil or
        (types != nil and length(types) == length(wanted) and
           wanted |> Enum.zip(types) |> Enum.all?(fn {given, taken} -> inside?.(given, taken) end))

    takes? and inside?.(result || any, promised || any)
  end

  defp form_within?(_, _, _), do: false

  defp field_within?(fields, {key, type, need}, inside?) do
    case List.keyfind(fields, key, 0) do
      {_, small, small_need} ->
        (small_need == :required or need == :optional) and inside?.(small, type)

      nil ->
        false
    end
  end

  # A limit of `nil` is no limit, and a range without one does not fit into a range that has one.
  defp above?(_, nil), do: true
  defp above?(low, limit), do: low != nil and low >= limit
  defp below?(_, nil), do: true
  defp below?(high, limit), do: high != nil and high <= limit

  # -- Built-in types ----------------------------------------------------------------------------

  defp built_in(_, name, arguments, _) when is_map_key(@plain, name) and arguments in [[], :any],
    do: @plain[name]

  defp built_in(_, :boolean, [], _), do: union([{:literal, true}, {:literal, false}])
  defp built_in(_, :number, [], _), do: union([{:integer, nil, nil}, :float])
  defp built_in(_, :timeout, [], _), do: union([{:integer, 0, nil}, {:literal, :infinity}])
  defp built_in(_, :identifier, [], _), do: union([:pid, :reference, :port])
  defp built_in(_, :mfa, [], _), do: {:tuple, forms([:atom, :atom, {:integer, 0, 255}])}
  defp built_in(_, :string, [], _), do: {:list, {:form, @plain.char}, false}
  defp built_in(_, :nonempty_string, [], _), do: {:list, {:form, @plain.char}, true}
  defp built_in(_, :range, [low, high], _), do: {:integer, number(low), number(high)}
  defp built_in(_, :binary, [base, unit], _), do: {:bits, number(base), number(unit)}
  defp built_in(_, :union, types, scope), do: {:union, Enum.map(types, &{&1, scope})}
  defp built_in(_, :tuple, types, scope), do: {:tuple, Enum.map(types, &{&1, scope})}
  defp built_in(_, :map, fields, scope), do: map(fields, scope)
  defp built_in(_, :list, [], _), do: {:list, {:form, :any}, false}
  defp built_in(_, :nonempty_list, [], _), do: {:list, {:form, :any}, true}
  defp built_in(_, :list, [type], scope), do: {:list, {type, scope}, false}
  defp built_in(_, :nonempty_list, [type], scope), do: {:list, {type, scope}, true}
  defp built_in(_, :bounded_fun, [type, _], scope), do: built_in(type, :fun, elem(type, 3), scope)

  defp built_in(_, :fun, [{:type, _, :product, types}, result], scope),
    do: {:function, Enum.map(types, &{&1, scope}), {result, scope}}

  defp built_in(_, :fun, [_, result], scope), do: {:function, nil, {result, scope}}

  defp built_in(_, :iodata, [], _), do: @iodata_form
  defp built_in(_, :iolist, [], _), do: @iolist_form

  # What a list is that may end in something other than `[]`.
  defp built_in(_, :maybe_improper_list, [], _),
    do: {:union, [{:form, {:literal, []}}, any_cell()]}

  defp built_in(_, :nonempty_maybe_improper_list, [], _), do: elem(any_cell(), 1)

  defp built_in(type, :maybe_improper_list, [element, rest], scope) do
    element = {element, scope}
    more = {:form, {:union, [{type, scope}, {rest, scope}]}}
    {:union, [{:form, {:list, element, false}}, {:form, {:cell, element, more}}]}
  end

  defp built_in({_, line, _, _}, :nonempty_maybe_improper_list, [element, rest] = types, scope) do
    more = {{:type, line, :maybe_improper_list, types}, scope}
    {:cell, {element, scope}, {:form, {:union, [more, {rest, scope}]}}}
  end

  defp built_in(type, :nonempty_improper_list, [element, rest], scope),
    do: {:cell, {element, scope}, {:form, {:union, [{type, scope}, {rest, scope}]}}}

  defp built_in(type, _, _, _), do: unknown(type)

  defp union(forms), do: {:union, forms(forms)}
  defp any_cell, do: {:form, {:cell, {:form, :any}, {:form, :any}}}
  defp forms(forms), do: Enum.map(forms, &{:form, &1})

  defp map(fields, scope) do
    {named, others} =
      Enum.split_with(fields, fn {_, _, _, [key, _]} -> elem(key, 0) in [:atom, :integer] end)

    named =
      for {_, _, kind, [key, type]} <- named do
        {elem(key, 2), {type, scope},
         if(kind == :map_field_exact, do: :required, else: :optional)}
      end

    {:map, named, for({_, _, _, [key, type]} <- others, do: {{key, scope}, {type, scope}})}
  end

  # -- Showing a type ----------------------------------------------------------------------------

  @doc """
  The type as somebody would write it. That is what stands in the source, or else the nearest type with a name.

      iex> alias Sequent.Types.Form
      iex> program = Sequent.Program.new()
      iex> scope = Form.scope(:new, A)
      iex> {:union, [_, list, _]} = Form.of(program, {{:type, 0, :iodata, []}, scope})
      iex> Form.written(list)
      {:type, 0, :iolist, []}
      iex> Form.written({:form, {:tuple, [{:form, {:literal, :ok}}, {{:type, 7, :integer, []}, scope}]}})
      {:type, 0, :tuple, [{:atom, 0, :ok}, {:type, 7, :integer, []}]}
  """
  @spec written(typed()) :: type()
  def written({:form, form}), do: written_form(form)
  def written({type, _}), do: type

  defp written_form(@iodata_form), do: {:type, 0, :iodata, []}
  defp written_form(@iolist_form), do: {:type, 0, :iolist, []}
  defp written_form({:list, @io_element, false}), do: {:type, 0, :iolist, []}
  defp written_form({:literal, atom}) when is_atom(atom), do: {:atom, 0, atom}
  defp written_form({:literal, []}), do: {:type, 0, nil, []}
  defp written_form({:literal, number}), do: {:integer, 0, number}

  defp written_form({:integer, low, high}) when is_integer(low) and is_integer(high),
    do: {:type, 0, :range, [{:integer, 0, low}, {:integer, 0, high}]}

  defp written_form({:list, element, false}), do: {:type, 0, :list, [written(element)]}
  defp written_form({:list, element, true}), do: {:type, 0, :nonempty_list, [written(element)]}

  defp written_form({:cell, head, tail}),
    do: {:type, 0, :nonempty_maybe_improper_list, [written(head), written(tail)]}

  defp written_form({kind, types}) when kind in [:tuple, :union],
    do: {:type, 0, kind, Enum.map(types, &written/1)}

  defp written_form({:map, _, _}), do: {:type, 0, :map, []}
  defp written_form({:partly, type, _, _}), do: type

  defp written_form(form) do
    name = Enum.find_value(@plain, fn {name, plain} -> plain == form and name end)
    {:type, 0, name || :term, []}
  end

  # -- Types with a name -------------------------------------------------------------------------

  # Types that Elixir adds without a module.
  defp remote(_, _, {:elixir, :struct}, [], _), do: :struct
  defp remote(_, _, {:elixir, :charlist}, [], _), do: {:list, {:form, @plain.char}, false}
  defp remote(_, _, {:elixir, :nonempty_charlist}, [], _), do: {:list, {:form, @plain.char}, true}
  defp remote(_, _, {:elixir, :keyword}, [], _), do: keyword({:form, :any})
  defp remote(_, {_, scope}, {:elixir, :keyword}, [type], _), do: keyword({type, scope})

  defp remote(program, {_, scope}, {:elixir, :as_boolean}, [type], depth),
    do: read(program, {type, scope}, depth + 1)

  defp remote(_, {type, _}, {:elixir, _}, _, _), do: unknown(type)

  defp remote(_, _, {Enumerable, :t}, _, _),
    do:
      {:partly, @enumerable, {:form, :any}, {:form, union([{:list, {:form, :any}, false}, :map])}}

  defp remote(program, {type, scope}, {module, name}, arguments, depth),
    do: named(program, {type, scope}, {scope.side, module, name}, arguments, depth)

  defp keyword(value), do: {:list, {:form, {:tuple, [{:form, :atom}, value]}}, false}

  # `MapSet` says nothing about what is inside. It is a set of Erlang, version 2: a map from each element to `[]`.
  defp named(_, {_, scope}, {_, MapSet, :internal}, [element], _),
    do: {:map, [], [{{element, scope}, {:form, {:literal, []}}}]}

  # Follows a name to its definition. What is opaque to the module that uses it stays unknown.
  defp named(program, {type, scope}, {side, module, name}, arguments, depth) do
    case Program.type(program, side, module, {name, length(arguments)}) do
      {_, _, :opaque} when module != scope.module ->
        unknown(type)

      {definition, parameters, _} ->
        variables = parameters |> Enum.zip(Enum.map(arguments, &{&1, scope})) |> Map.new()

        read(
          program,
          {definition, %{side: side, module: module, variables: variables}},
          depth + 1
        )

      nil ->
        unknown(type)
    end
  end
end
