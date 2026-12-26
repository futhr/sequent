defmodule Sequent.Program do
  @moduledoc """
  The code that a check can look at, shared by all its workers.

  Modules are read when they are first needed. Each function is stored on its own, so a worker copies only
  what it uses.

  A program has two sides. Side `:new` is the code on the code path. Side `:old` exists only when two
  versions are compared, and holds the modules of the earlier version. A module that is not among
  them, such as one from the standard library, is the same on both sides.
  """

  alias Sequent.Reader

  @enforce_keys [:table]
  defstruct [:table]

  @type t :: %__MODULE__{table: :ets.table()}
  @type side :: :new | :old

  @typedoc "A function of one side."
  @type function_id :: {side(), module(), atom(), arity()}

  @doc """
  Starts a program. It belongs to the calling process and goes away with it.

  `:new` and `:old` are lists of `.beam` file contents that take the place of the code path.
  """
  @spec new(keyword()) :: t()
  def new(opts \\ []) do
    program = %__MODULE__{table: :ets.new(__MODULE__, [:public, :set, read_concurrency: true])}

    for side <- [:new, :old], binary <- Keyword.get(opts, side, []) do
      with {:ok, module} <- Reader.beam(binary), do: store(program, side, module.module, module)
    end

    program
  end

  @doc "The clauses of a function, or `nil` when there is no code for it."
  @spec clauses(t(), function_id()) :: [Reader.clause()] | nil
  def clauses(program, {side, module, name, arity}) do
    side = side_of(program, side, module)
    ensure_read(program, side, module)
    lookup(program, {:clauses, side, module, {name, arity}})
  end

  @doc "The declared signatures of a function. Most functions have none or one."
  @spec signatures(t(), function_id()) :: [Reader.signature()]
  def signatures(program, {side, module, name, arity}) do
    side = side_of(program, side, module)
    ensure_read(program, side, module)
    lookup(program, {:spec, side, module, {name, arity}}) || []
  end

  @doc "The definition of a named type and the names of its parameters."
  @spec type(t(), side(), module(), Reader.name()) :: {tuple(), [atom()]} | nil
  def type(program, side, module, name) do
    side = side_of(program, side, module)
    ensure_read(program, side, module)
    lookup(program, {:type, side, module, name})
  end

  @doc "The names of all functions in a module, private ones included."
  @spec functions(t(), side(), module()) :: [Reader.name()]
  def functions(program, side, module), do: info(program, side, module).functions

  @doc "The names of the public functions in a module."
  @spec exports(t(), side(), module()) :: MapSet.t(Reader.name())
  def exports(program, side, module), do: info(program, side, module).exports

  @doc "The source file of a module, as the compiler recorded it."
  @spec file(t(), side(), module()) :: String.t() | nil
  def file(program, side, module), do: info(program, side, module).file

  @doc "Why a module could not be read, or `nil`."
  @spec problem(t(), side(), module()) :: Reader.problem() | nil
  def problem(program, side, module), do: info(program, side, module).problem

  @doc """
  The side that a module belongs to when it is reached from `side`.

  Code of the old version calls the old version of other modules, as far as there is one.
  """
  @spec side_of(t(), side(), module()) :: side()
  def side_of(program, :old, module) do
    if :ets.member(program.table, {:module, :old, module}), do: :old, else: :new
  end

  def side_of(_, :new, _), do: :new

  @doc "Does the earlier version have this module?"
  @spec two_versions?(t(), module()) :: boolean()
  def two_versions?(program, module), do: :ets.member(program.table, {:module, :old, module})

  @doc "The modules that were given for a side."
  @spec modules(t(), side()) :: [module()]
  def modules(program, side) do
    program.table |> :ets.match({{:module, side, :"$1"}, :_}) |> Enum.map(&hd/1) |> Enum.sort()
  end

  @doc """
  Computes something once and remembers it for all workers.

  Two workers may compute it at the same time. Both get the same result, because everything
  stored here depends only on the code.
  """
  @spec remember(t(), term(), (-> result)) :: result when result: term()
  def remember(program, key, fun) do
    case :ets.lookup(program.table, {:memo, key}) do
      [{_, value}] ->
        value

      [] ->
        value = fun.()
        :ets.insert(program.table, {{:memo, key}, value})
        value
    end
  end

  defp info(program, side, module) do
    side = side_of(program, side, module)
    ensure_read(program, side, module)
    lookup(program, {:module, side, module})
  end

  defp ensure_read(program, side, module) do
    unless :ets.member(program.table, {:module, side, module}) do
      case Reader.module(module) do
        {:ok, read} -> store(program, side, module, read)
        {:error, problem} -> store_problem(program, side, module, problem)
      end
    end
  end

  defp store(program, side, module, read) do
    rows =
      for({name, clauses} <- read.clauses, do: {{:clauses, side, module, name}, clauses}) ++
        for({name, spec} <- read.specs, do: {{:spec, side, module, name}, spec}) ++
        for {name, type} <- read.types, do: {{:type, side, module, name}, type}

    info = %{
      functions: read.clauses |> Map.keys() |> Enum.sort(),
      exports: read.exports,
      file: read.file,
      problem: nil
    }

    # The module row comes last: when it is there, the rest is too.
    :ets.insert(program.table, rows)
    :ets.insert(program.table, {{:module, side, module}, info})
  end

  defp store_problem(program, side, module, problem) do
    info = %{functions: [], exports: MapSet.new(), file: nil, problem: problem}
    :ets.insert(program.table, {{:module, side, module}, info})
  end

  defp lookup(program, key) do
    case :ets.lookup(program.table, key) do
      [{_, value}] -> value
      [] -> nil
    end
  end
end
