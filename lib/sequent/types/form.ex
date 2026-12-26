defmodule Sequent.Types.Form do
  @moduledoc """
  The one form in which Sequent sees a type.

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
  | `:tuple`, `{:tuple, elements}` | |
  | `:map`, `{:map, named, others}` | `named` has literal keys, `others` has types for keys |
  | `:struct` | a map with an atom under `:__struct__` |
  | `{:function, arity, result}` | both can be `nil` |
  | `{:union, types}` | |
  | `{:partly, type, wider, narrower}` | not understood; it lies between two types that are |
  """

  alias Sequent.Program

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
          | :tuple
          | {:tuple, [typed()]}
          | :map
          | {:map, [field()], [{typed(), typed()}]}
          | :struct
          | {:function, arity() | nil, typed() | nil}
          | {:union, [typed()]}
          | {:partly, type(), typed(), typed()}

  # Aliases that lead only to other aliases stop here.
  @longest_chain 50

  @binary {:bits, 0, 8}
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

  @doc "The scope of a signature: its module, and the bounds of its `when` variables."
  @spec scope(Program.side(), module() | nil, %{atom() => type()}) :: scope()
  def scope(side, module, bounds \\ %{}) do
    outer = %{side: side, module: module, variables: %{}}
    # A bound can mention other variables. One level of that is followed.
    inner = %{outer | variables: Map.new(bounds, fn {name, type} -> {name, {type, outer}} end)}
    %{outer | variables: Map.new(bounds, fn {name, type} -> {name, {type, inner}} end)}
  end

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

  defp read(program, {type, scope}, depth) do
    case type do
      {:ann_type, _, [_, type]} ->
        read(program, {type, scope}, depth + 1)

      {:var, _, name} ->
        variable(program, type, scope.variables[name], depth)

      {:atom, _, atom} ->
        {:literal, atom}

      {:integer, _, _} ->
        {:literal, number(type)}

      {:op, _, _, _} ->
        {:literal, number(type)}

      {:op, _, _, _, _} ->
        {:literal, number(type)}

      {:type, _, name, arguments} ->
        built_in(type, name, arguments, scope)

      {:user_type, _, name, arguments} ->
        named(program, type, scope, name, arguments, scope, depth)

      {:remote_type, _, [{:atom, _, m}, {:atom, _, name}, arguments]} ->
        remote(program, type, {m, name}, arguments, scope, depth)

      _ ->
        unknown(type)
    end
  end

  defp variable(_, type, nil, _), do: unknown(type)
  defp variable(program, _, bound, depth), do: read(program, bound, depth + 1)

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

  defp built_in(_, :fun, [arguments, result], scope) do
    arity = with {:type, _, :product, types} <- arguments, do: length(types), else: (_ -> nil)
    {:function, arity, {result, scope}}
  end

  # Lists of bytes, binaries and further such lists, which may end in a binary.
  defp built_in(type, :iodata, [], _) do
    {:partly, type, {:form, union([@binary, list(:any)])},
     {:form, union([@binary, list(@binary)])}}
  end

  defp built_in(type, :iolist, [], _),
    do: {:partly, type, {:form, list(:any)}, {:form, list(@binary)}}

  defp built_in(type, _, _, _), do: unknown(type)

  defp union(forms), do: {:union, forms(forms)}
  defp list(form), do: {:list, {:form, form}, false}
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

  # -- Types with a name -------------------------------------------------------------------------

  # Types that Elixir adds without a module.
  defp remote(_, _, {:elixir, :struct}, [], _, _), do: :struct

  defp remote(_, _, {:elixir, name}, [], _, _) when name in [:charlist],
    do: {:list, {:form, @plain.char}, false}

  defp remote(_, _, {:elixir, :nonempty_charlist}, [], _, _),
    do: {:list, {:form, @plain.char}, true}

  defp remote(_, _, {:elixir, :keyword}, [], _, _), do: keyword({:form, :any})
  defp remote(_, _, {:elixir, :keyword}, [type], scope, _), do: keyword({type, scope})

  defp remote(program, _, {:elixir, :as_boolean}, [type], scope, depth),
    do: read(program, {type, scope}, depth + 1)

  defp remote(_, type, {:elixir, _}, _, _, _), do: unknown(type)

  defp remote(program, type, {module, name}, arguments, scope, depth) do
    named(program, type, %{scope | module: module}, name, arguments, scope, depth)
  end

  defp keyword(value), do: {:list, {:form, {:tuple, [{:form, :atom}, value]}}, false}

  # Follows a name to its definition. What is opaque to this module stays unknown.
  defp named(program, type, there, name, arguments, here, depth) do
    case Program.type(program, there.side, there.module, {name, length(arguments)}) do
      {_, _, :opaque} when there.module != here.module ->
        unknown(type)

      {definition, parameters, _} ->
        variables = parameters |> Enum.zip(Enum.map(arguments, &{&1, here})) |> Map.new()
        read(program, {definition, %{there | variables: variables}}, depth + 1)

      nil ->
        unknown(type)
    end
  end
end
