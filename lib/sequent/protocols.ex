defmodule Sequent.Protocols do
  # There is at most one such name for each protocol and struct of the project.
  # credo:disable-for-this-file Credo.Check.Warning.UnsafeToAtom

  @moduledoc """
  Reads a function of a protocol as one that has a clause for each implementation.

      defprotocol Shape do
        def area(shape)
      end

  The compiler makes an `area/1` that looks for a module while the program runs and calls it. Nobody can say what that does by
  reading it. When the protocol belongs to the project, all of its implementations do too, and then it does the same as this:

      def area(%{__struct__: Square} = shape), do: Shape.Square.area(shape)
      def area(%{__struct__: Box} = shape), do: Shape.Box.area(shape)
      def area(shape) when is_integer(shape), do: Shape.Integer.area(shape)
      def area(shape), do: raise(Protocol.UndefinedError, protocol: Shape, value: shape)

  Everything else follows from these clauses: whether it is pure, what it calls, and whether it returns.

  A protocol of a package can have implementations that the program does not know. There, only a struct leads to the function that is
  called, see `implementation/3`.
  """

  alias Sequent.Program
  alias Sequent.Reader

  # The types that are no structs, with the test that the compiler makes for each.
  @built_in %{
    Atom => :is_atom,
    BitString => :is_bitstring,
    Float => :is_float,
    Function => :is_function,
    Integer => :is_integer,
    List => :is_list,
    Map => :is_map,
    PID => :is_pid,
    Port => :is_port,
    Reference => :is_reference,
    Tuple => :is_tuple
  }

  @doc "The functions that a module declares as a protocol. A module that is none has no such functions."
  @spec functions(%{Reader.name() => [Reader.clause()]}) :: [Reader.name()]
  def functions(clauses), do: said(clauses[{:__protocol__, 1}], :functions) || []

  @doc """
  The clauses of a function of a protocol, or `nil` when not all implementations are known.

  `original` are the clauses that the compiler made. Their variables and lines are kept.
  """
  @spec clauses(Program.t(), module(), atom(), original :: [Reader.clause()]) ::
          [Reader.clause()] | nil
  def clauses(program, protocol, name, [{meta, [value | rest], [], _}]) do
    if closed?(program, protocol) do
      known = implementations(program, protocol)
      call = fn module -> {{:., meta, [module, name]}, meta, [value | rest]} end
      otherwise = otherwise(program, protocol, known, {meta, value, call})
      clause = fn first, guards, body -> {meta, [first | rest], guards, body} end

      structs =
        for {type, module} <- Enum.sort(known),
            type != Any and not is_map_key(@built_in, type),
            do: clause.(struct(type, value, meta), [], call.(module))

      # A struct without an implementation is not taken for a map.
      variable = {:struct, meta, __MODULE__}
      other = clause.(struct(variable, value, meta), [test(:is_atom, variable, meta)], otherwise)

      built_in =
        for {type, test} <- Enum.sort(@built_in),
            module = known[type],
            do: clause.(value, [test(test, value, meta)], call.(module))

      structs ++ [other | built_in] ++ [clause.(value, [], otherwise)]
    end
  end

  def clauses(_, _, _, _), do: nil

  defp struct(type, value, meta),
    do: {:=, meta, [{:%{}, meta, [__struct__: type]}, value]}

  defp test(name, value, meta), do: {{:., meta, [:erlang, name]}, meta, [value]}

  # The last clause of `impl_for/1` says what happens to a value that no implementation is made for.
  defp otherwise(program, protocol, known, {meta, value, call}) do
    if fallback?(program, protocol) do
      call.(known[Any] || Module.concat(protocol, Any))
    else
      fields = [protocol: protocol, value: value]
      exception = {{:., meta, [Protocol.UndefinedError, :exception]}, meta, [fields]}
      {{:., meta, [:erlang, :error]}, meta, [exception]}
    end
  end

  # With `@fallback_to_any true`. Otherwise an implementation for `Any` is only there for `@derive`.
  defp fallback?(program, protocol) do
    not match?(
      {_, _, _, nil},
      List.last(Program.clauses(program, {:new, protocol, :impl_for, 1}))
    )
  end

  @doc """
  What `t()` of a protocol stands for: all values that have an implementation. `nil` when not all implementations are known.

  The compiler declares it as `term()`. Its own type checker reads it as we do.
  """
  @spec type(Program.t(), module()) :: Reader.type() | nil
  def type(program, protocol) do
    if closed?(program, protocol) and not fallback?(program, protocol) do
      types = program |> implementations(protocol) |> Map.delete(Any) |> Map.keys() |> Enum.sort()
      if types != [], do: {{:type, 0, :union, Enum.map(types, &values(program, &1))}, [], :type}
    end
  end

  @types %{
    Atom => :atom,
    BitString => :bitstring,
    Float => :float,
    Function => :function,
    Integer => :integer,
    List => :list,
    PID => :pid,
    Port => :port,
    Reference => :reference
  }

  # A struct is a map, but the implementation for `Map` is not its own.
  defp values(_, Map) do
    any = {:type, 0, :any, []}
    no_struct = [{:atom, 0, :__struct__}, {:type, 0, :none, []}]
    {:type, 0, :map, for(pair <- [no_struct, [any, any]], do: {:type, 0, :map_field_assoc, pair})}
  end

  defp values(_, type) when is_map_key(@types, type), do: {:type, 0, @types[type], []}
  defp values(_, Tuple), do: {:type, 0, :tuple, :any}

  defp values(program, struct) do
    if Program.type(program, :new, struct, {:t, 0}),
      do: {:remote_type, 0, [{:atom, 0, struct}, {:atom, 0, :t}, []]},
      else: {:type, 0, :map, [field(:__struct__, {:atom, 0, struct}) | fields(program, struct)]}
  end

  # The struct says `defstruct` but no `@type`, so its fields can hold anything.
  defp fields(program, struct) do
    case Program.clauses(program, {:new, struct, :__struct__, 0}) do
      [{_, _, _, {:%{}, _, fields}}] ->
        for {name, _} <- fields, name != :__struct__, do: field(name, {:type, 0, :any, []})

      _ ->
        [{:type, 0, :map_field_assoc, [{:type, 0, :any, []}, {:type, 0, :any, []}]}]
    end
  end

  defp field(name, type), do: {:type, 0, :map_field_exact, [{:atom, 0, name}, type]}

  # Are all implementations known? While two versions are compared, `Sequent.Against.Late` follows such calls.
  defp closed?(program, protocol) do
    program.own != nil and Program.modules(program, :old) == [] and
      Program.own?(program, protocol)
  end

  # For each type the module whose functions are called.
  defp implementations(program, protocol) do
    for module <- Program.with_public(program, {:__impl__, 1}),
        about = Program.clauses(program, {:new, module, :__impl__, 1}),
        said(about, :protocol) == protocol,
        into: %{},
        do: {said(about, :for), said(about, :target) || module}
  end

  @doc """
  The function that a protocol calls for a struct, or `nil` when that is not known, or when the function belongs to no
  protocol.
  """
  @spec implementation(Program.t(), Program.function_id(), module()) ::
          Program.function_id() | nil
  def implementation(program, {side, protocol, name, arity}, struct) do
    module = Module.concat(protocol, struct)

    if Program.defined?(program, {side, protocol, :__protocol__, 1}) and
         Program.defined?(program, {side, module, :__impl__, 1}) do
      about = Program.clauses(program, {side, module, :__impl__, 1})
      found = {side, said(about, :target) || module, name, arity}
      if Program.defined?(program, found), do: found
    end
  end

  # What a function such as `__impl__/1` gives for a literal argument.
  defp said(nil, _), do: nil

  defp said(clauses, what) do
    Enum.find_value(clauses, fn {_, arguments, _, body} -> if arguments == [what], do: body end)
  end
end
