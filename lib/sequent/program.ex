defmodule Sequent.Program do
  @moduledoc """
  The code that a check can look at, shared by all its workers.

  Modules are read when they are first needed. Each function is stored on its own, so a worker copies only
  what it uses.

  A program has two sides. Side `:new` is the code on the code path. Side `:old` exists only when two
  versions are compared, and holds the modules of the earlier version. A module that belongs to
  neither, such as one from the standard library, is the same on both sides.

  A module that only one of the versions has does not exist on the other side. It is not looked for on the
  code path either, where a leftover from another build could be found.
  """

  alias Sequent.Contract
  alias Sequent.Library
  alias Sequent.Reader

  @enforce_keys [:table]
  defstruct [:table, :own, versions: %{new: [], old: []}]

  @type t :: %__MODULE__{
          table: :ets.table(),
          own: MapSet.t(module()) | nil,
          versions: %{side() => [module()]}
        }
  @type side :: :new | :old

  @typedoc "A function of one side."
  @type function_id :: {side(), module(), atom(), arity()}

  @doc """
  Starts a program. It belongs to the calling process and goes away with it.

  `:new` and `:old` are lists of `.beam` file contents that take the place of the code path. `:files` does the same for one
  version, as a map from modules to such contents, and each of them is read only when it is needed. `:unread` is a list
  of modules whose code is not looked at. A call into one of them is an unknown. `:own` lists the modules of the
  project. Positions in answers point into them.
  """
  @spec new(keyword()) :: t()
  def new(opts \\ []) do
    program = %__MODULE__{table: :ets.new(__MODULE__, [:public, :set, read_concurrency: true])}

    for module <- Keyword.get(opts, :unread, []),
        do: store_problem(program, :new, module, :unread)

    versions =
      for side <- [:new, :old], into: %{} do
        modules =
          for binary <- Keyword.get(opts, side, []), {:ok, module} <- [Reader.beam(binary)] do
            store(program, side, module.module, module)
            put(program, {:beam, side, module.module}, binary)
            module.module
          end

        {side, Enum.sort(modules)}
      end

    if versions.old != [] do
      for module <- versions.new -- versions.old,
          do: store_problem(program, :old, module, :not_in_version)

      for module <- versions.old -- versions.new,
          do: store_problem(program, :new, module, :not_in_version)
    end

    files = Keyword.get(opts, :files, %{})
    for {module, binary} <- files, do: put(program, {:beam, :new, module}, binary)
    versions = Map.update!(versions, :new, &Enum.sort(&1 ++ Map.keys(files)))

    own = if modules = opts[:own], do: MapSet.new(modules)
    %{program | versions: versions, own: own}
  end

  @doc """
  Does this module belong to the project? Without a list of its modules, everything does that is not part of
  Elixir's or Erlang's standard library.
  """
  @spec own?(t(), module()) :: boolean()
  def own?(%{own: nil}, module), do: not Library.standard?(module)
  def own?(%{own: own}, module), do: MapSet.member?(own, module)

  @doc "The clauses of a function, or `nil` when there is no code for it."
  @spec clauses(t(), function_id()) :: [Reader.clause()] | nil
  def clauses(program, {side, module, name, arity}) do
    side = side_of(program, side, module)
    ensure_read(program, side, module)
    lookup(program, {:clauses, side, module, {name, arity}})
  end

  @doc "Is there code for this function?"
  @spec defined?(t(), function_id()) :: boolean()
  def defined?(program, {side, module, name, arity}) do
    side = side_of(program, side, module)
    ensure_read(program, side, module)
    :ets.member(program.table, {:clauses, side, module, {name, arity}})
  end

  @doc "The declared signatures of a function. Most functions have none or one."
  @spec signatures(t(), function_id()) :: [Reader.signature()]
  def signatures(program, {side, module, name, arity}) do
    side = side_of(program, side, module)
    ensure_read(program, side, module)
    lookup(program, {:spec, side, module, {name, arity}}) || []
  end

  @doc "The definition of a named type."
  @spec type(t(), side(), module(), Reader.name()) :: Reader.type() | nil
  def type(program, side, module, name) do
    side = side_of(program, side, module)
    ensure_read(program, side, module)
    lookup(program, {:type, side, module, name})
  end

  @doc "The names of all functions in a module, private ones included. Contracts are not among them."
  @spec functions(t(), side(), module()) :: [Reader.name()]
  def functions(program, side, module), do: info(program, side, module).functions

  @doc "The names under which `Sequent.Contract` keeps what was written in a module."
  @spec written(t(), module()) :: [Reader.name()]
  def written(program, module), do: info(program, :new, module).written

  @doc "What was written for one of these names, as source."
  @spec text(t(), module(), Reader.name()) :: String.t() | nil
  def text(program, module, name) do
    ensure_read(program, :new, module)
    lookup(program, {:text, module, name})
  end

  @doc "The names of the public functions in a module."
  @spec exports(t(), side(), module()) :: MapSet.t(Reader.name())
  def exports(program, side, module), do: info(program, side, module).exports

  @doc "The source file of a module, as the compiler recorded it."
  @spec file(t(), side(), module()) :: String.t() | nil
  def file(program, side, module), do: info(program, side, module).file

  @doc "The contents of the `.beam` file that the newer code of a module comes from, or `nil`."
  @spec beam(t(), module()) :: binary() | nil
  def beam(program, module) do
    with :error <- recall(program, {:beam, :new, module}),
         {^module, binary, _} <- :code.get_object_code(module) do
      binary
    else
      {:ok, binary} -> binary
      :error -> nil
    end
  end

  @doc "Why a module could not be read, or `nil`."
  @spec problem(t(), side(), module()) :: Reader.problem() | :not_in_version | :unread | nil
  def problem(program, side, module), do: info(program, side, module).problem

  @doc """
  Is a module that both versions have the same machine code in both? A module that only one of them has is not.
  """
  @spec same_code?(t(), module()) :: boolean()
  def same_code?(program, module) do
    info(program, :new, module).digest == info(program, :old, module).digest
  end

  @doc """
  The side that a module belongs to when it is reached from `side`.

  Code of the old version calls the old version of other modules, as far as there is one.
  """
  @spec side_of(t(), side(), module()) :: side()
  def side_of(program, :old, module) do
    if :ets.member(program.table, {:module, :old, module}), do: :old, else: :new
  end

  def side_of(_, :new, _), do: :new

  @doc "Is this one of the modules that are compared?"
  @spec two_versions?(t(), module()) :: boolean()
  def two_versions?(program, module), do: :ets.member(program.table, {:module, :old, module})

  @doc "The modules that were given for a side."
  @spec modules(t(), side()) :: [module()]
  def modules(program, side), do: Map.fetch!(program.versions, side)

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

  @doc "Stores a row that all workers can read with `recall/2`."
  @spec put(t(), term(), term()) :: true
  def put(program, key, value), do: :ets.insert(program.table, {{:memo, key}, value})

  @doc "Reads a row that `put/3` or `remember/3` stored."
  @spec recall(t(), term()) :: {:ok, term()} | :error
  def recall(program, key) do
    case :ets.lookup(program.table, {:memo, key}) do
      [{_, value}] -> {:ok, value}
      [] -> :error
    end
  end

  defp info(program, side, module) do
    side = side_of(program, side, module)
    ensure_read(program, side, module)
    lookup(program, {:module, side, module})
  end

  defp ensure_read(program, side, module) do
    unless :ets.member(program.table, {:module, side, module}) do
      read =
        case recall(program, {:beam, side, module}) do
          {:ok, binary} -> Reader.beam(binary)
          :error -> Reader.module(module)
        end

      case read do
        {:ok, read} -> store(program, side, module, read)
        {:error, problem} -> store_problem(program, side, module, problem)
      end
    end
  end

  defp store(program, side, module, read) do
    {written, functions} =
      read.clauses |> Map.keys() |> Enum.sort() |> Enum.split_with(&Contract.kept?(elem(&1, 0)))

    kept = for name <- written, do: {name, Contract.unpack(read.clauses[name])}

    rows =
      for(name <- functions, do: {{:clauses, side, module, name}, read.clauses[name]}) ++
        for({name, {_, clauses}} <- kept, do: {{:clauses, side, module, name}, clauses}) ++
        for({name, {text, _}} <- kept, side == :new, do: {{:text, module, name}, text}) ++
        for({name, spec} <- read.specs, do: {{:spec, side, module, name}, spec}) ++
        for {name, type} <- read.types, do: {{:type, side, module, name}, type}

    info = %{
      functions: functions,
      written: written,
      exports: read.exports,
      file: read.file,
      digest: read.digest,
      problem: read.problem
    }

    # The module row comes last: when it is there, the rest is too.
    :ets.insert(program.table, rows)
    :ets.insert(program.table, {{:module, side, module}, info})
  end

  defp store_problem(program, side, module, problem) do
    info = %{
      functions: [],
      written: [],
      exports: MapSet.new(),
      file: nil,
      digest: nil,
      problem: problem
    }

    :ets.insert(program.table, {{:module, side, module}, info})
  end

  defp lookup(program, key) do
    case :ets.lookup(program.table, key) do
      [{_, value}] -> value
      [] -> nil
    end
  end
end
