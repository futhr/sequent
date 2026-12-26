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

  A program that was made from a `Sequent.Index` notes everything that it is asked for in `Sequent.Reads`. So it is known what
  an answer was made from.
  """

  alias Sequent.Contract
  alias Sequent.Index
  alias Sequent.Library
  alias Sequent.Protocols
  alias Sequent.Reader
  alias Sequent.Reads

  @enforce_keys [:table]
  defstruct [:table, :own, :index, models: %{}, versions: %{new: [], old: []}]

  @type t :: %__MODULE__{
          table: :ets.table(),
          own: MapSet.t(module()) | nil,
          index: Index.t() | nil,
          models: %{mfa() => mfa()},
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

  `:index` is a `Sequent.Index` of a project. It takes the place of `:files` and `:own`.

  `:models` has functions that a proof reads in place of others, see `Sequent.Modelled`.
  """
  @spec new(keyword()) :: t()
  def new(opts \\ []) do
    opts = from_index(opts)
    table = :ets.new(__MODULE__, [:public, :set, read_concurrency: true])
    models = Keyword.get(opts, :models, %{})
    program = %__MODULE__{table: table, index: opts[:index], models: models}

    for module <- Keyword.get(opts, :unread, []),
        do: store_problem(program, :new, module, :unread)

    versions =
      Map.new([:new, :old], &{&1, program |> read(&1, Keyword.get(opts, &1, [])) |> Enum.sort()})

    if versions.old != [] do
      for module <- versions.new -- versions.old,
          do: store_problem(program, :old, module, :not_in_version)

      for module <- versions.old -- versions.new,
          do: store_problem(program, :new, module, :not_in_version)
    end

    files = Keyword.get(opts, :files, %{})
    for {module, binary} <- files, do: :ets.insert(program.table, {{:beam, :new, module}, binary})
    versions = Map.update!(versions, :new, &Enum.sort(&1 ++ Map.keys(files)))

    own = if modules = opts[:own], do: MapSet.new(modules)
    %{program | versions: versions, own: own}
  end

  defp from_index(opts) do
    if index = opts[:index],
      do: [files: index.beams, own: Map.keys(index.modules)] ++ opts,
      else: opts
  end

  defp read(program, side, binaries) do
    for binary <- binaries, {:ok, module} <- [Reader.beam(binary)] do
      store(program, side, module.module, module)
      :ets.insert(program.table, {{:beam, side, module.module}, binary})
      module.module
    end
  end

  @doc """
  Does this module belong to the project? Without a list of its modules, everything does that is not part of
  Elixir's or Erlang's standard library.
  """
  @spec own?(t(), module()) :: boolean()
  def own?(%{own: nil}, module), do: module != :erlang and not Library.standard?(module)

  def own?(%{own: own} = program, module) do
    note(program, :own, module)
    MapSet.member?(own, module)
  end

  @doc "The function that a proof reads in place of this one, or `nil`. While two versions are compared there is none."
  @spec model(t(), mfa()) :: function_id() | nil
  def model(%{versions: %{old: [_ | _]}}, _), do: nil

  def model(program, function) do
    case program.models do
      %{^function => {module, name, arity}} -> {:new, module, name, arity}
      _ -> nil
    end
  end

  @doc "The clauses of a function, or `nil` when there is no code for it."
  @spec clauses(t(), function_id()) :: [Reader.clause()] | nil
  def clauses(program, {side, module, name, arity}) do
    note(program, :clauses, module, {name, arity})
    side = side_of(program, side, module)
    ensure_read(program, side, module)

    case lookup(program, {:clauses, side, module, {name, arity}}) do
      {:protocol, original} -> of_protocol(program, module, {name, arity}, original)
      clauses -> clauses
    end
  end

  defp of_protocol(program, module, {name, arity}, original) do
    remember(program, {:of_protocol, module, name, arity}, fn ->
      Protocols.clauses(program, module, name, original) || original
    end)
  end

  @doc "Is there code for this function?"
  @spec defined?(t(), function_id()) :: boolean()
  def defined?(program, {side, module, name, arity}) do
    note(program, :defined, module, {name, arity})
    side = side_of(program, side, module)
    ensure_read(program, side, module)
    :ets.member(program.table, {:clauses, side, module, {name, arity}})
  end

  @doc "The declared signatures of a function. Most functions have none or one."
  @spec signatures(t(), function_id()) :: [Reader.signature()]
  def signatures(program, {side, module, name, arity}) do
    note(program, :spec, module, {name, arity})
    side = side_of(program, side, module)
    ensure_read(program, side, module)
    lookup(program, {:spec, side, module, {name, arity}}) || []
  end

  @doc "The definition of a named type."
  @spec type(t(), side(), module(), Reader.name()) :: Reader.type() | nil
  def type(program, side, module, name) do
    note(program, :type, module, name)
    side = side_of(program, side, module)
    ensure_read(program, side, module)

    case lookup(program, {:type, side, module, name}) do
      {:protocol, original} ->
        remember(program, {:type_of_protocol, module}, fn ->
          Protocols.type(program, module) || original
        end)

      type ->
        type
    end
  end

  @doc "The names of all functions in a module, private ones included. Contracts are not among them."
  @spec functions(t(), side(), module()) :: [Reader.name()]
  def functions(program, side, module), do: info(program, side, module, :all).functions

  @doc "The names under which `Sequent.Contract` keeps what was written in a module."
  @spec written(t(), module()) :: [Reader.name()]
  def written(program, module), do: info(program, :new, module, :all).written

  @doc "What was written for one of these names, as source."
  @spec text(t(), module(), Reader.name()) :: String.t() | nil
  def text(program, module, name) do
    note(program, :clauses, module, name)
    ensure_read(program, :new, module)
    lookup(program, {:text, module, name})
  end

  @doc "The names of the public functions in a module."
  @spec exports(t(), side(), module()) :: MapSet.t(Reader.name())
  def exports(program, side, module), do: info(program, side, module, :all).exports

  @doc "Is this function public?"
  @spec public?(t(), function_id()) :: boolean()
  def public?(program, {side, module, name, arity}) do
    note(program, :public, module, {name, arity})
    MapSet.member?(info(program, side, module, :own).exports, {name, arity})
  end

  @doc """
  Does a call fail that names the module, because the module has no such public function?

  A private function cannot be called so, not even from its own module. `false` also stands for a module that is not there or cannot
  be read, and for one that takes such calls in `$handle_undefined_function/2`.
  """
  @spec absent?(t(), function_id()) :: boolean()
  def absent?(program, {side, module, _, _} = function) do
    not public?(program, function) and info(program, side, module, :own).problem == nil and
      not public?(program, {side, module, :"$handle_undefined_function", 2})
  end

  @doc "The modules of the project that have a public function of this name."
  @spec with_public(t(), Reader.name()) :: [module()]
  def with_public(%{index: nil} = program, name) do
    for module <- Enum.sort(program.own || modules(program, :new)),
        name in exports(program, :new, module),
        do: module
  end

  def with_public(program, name) do
    note(program, :with_public, nil, name)
    Index.with_public(program.index, name)
  end

  @doc "The source file of a module, as the compiler recorded it."
  @spec file(t(), side(), module()) :: String.t() | nil
  def file(program, side, module), do: info(program, side, module, :file).file

  @doc "The contents of the `.beam` file that the newer code of a module comes from, or `nil`."
  @spec beam(t(), module()) :: binary() | nil
  def beam(program, module) do
    note(program, :all, module)

    with :error <- given(program, {:beam, :new, module}),
         {^module, binary, _} <- :code.get_object_code(module) do
      binary
    else
      {:ok, binary} -> binary
      :error -> nil
    end
  end

  @doc "Why a module could not be read, or `nil`."
  @spec problem(t(), side(), module()) :: Reader.problem() | :not_in_version | :unread | nil
  def problem(program, side, module), do: info(program, side, module, :all).problem

  @doc """
  Is a module that both versions have the same machine code in both? A module that only one of them has is not.
  """
  @spec same_code?(t(), module()) :: boolean()
  def same_code?(program, module) do
    info(program, :new, module, :all).digest == info(program, :old, module, :all).digest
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
    case recall(program, key) do
      {:ok, value} ->
        value

      :error ->
        {value, reads} = if program.index, do: Reads.collect(fun), else: {fun.(), nil}
        put(program, key, value, reads)
        Reads.note({:remembered, key})
        value
    end
  end

  @doc """
  Stores a row that all workers can read with `recall/2`. `reads` is what the value was made from. Without it, an answer that
  uses the value is not found again after an edit.
  """
  @spec put(t(), term(), term(), Reads.t() | nil) :: true
  def put(program, key, value, reads \\ nil),
    do: :ets.insert(program.table, {{:memo, key}, value, reads})

  @doc "Reads a row that `put/4` or `remember/3` stored."
  @spec recall(t(), term()) :: {:ok, term()} | :error
  def recall(program, key) do
    case :ets.lookup(program.table, {:memo, key}) do
      [{_, value, _}] ->
        Reads.note({:remembered, key})
        {:ok, value}

      [] ->
        :error
    end
  end

  @doc "What was read for a row that `put/4` or `remember/3` stored, as far as that is known."
  @spec reads(t(), term()) :: Reads.t() | nil
  def reads(program, key) do
    case :ets.lookup(program.table, {:memo, key}) do
      [{_, _, reads}] -> reads
      [] -> nil
    end
  end

  @doc """
  Notes that something of a module was read. The functions here do that by themselves. This is for a reader of several things
  that depends on less than all of them.
  """
  @spec note(t(), Reads.kind(), module() | nil, Reader.name() | nil) :: :ok
  def note(program, kind, module, name \\ nil)

  # Two versions are compared without notes.
  def note(%{index: nil}, _, _, _), do: :ok

  # What does not belong to the project is the same as long as the packages are, unless the project gets a module of that name.
  def note(%{own: own}, kind, module, name) do
    if module == nil or MapSet.member?(own, module),
      do: Reads.note({kind, module, name}),
      else: Reads.note({:own, module, nil})
  end

  # What was handed over at the start.
  defp given(program, key) do
    case :ets.lookup(program.table, key) do
      [{_, value}] -> {:ok, value}
      [] -> :error
    end
  end

  defp info(program, side, module, kind) do
    note(program, kind, module)
    side = side_of(program, side, module)
    ensure_read(program, side, module)
    lookup(program, {:module, side, module})
  end

  defp ensure_read(program, side, module) do
    unless :ets.member(program.table, {:module, side, module}) do
      read =
        case given(program, {:beam, side, module}) do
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
    {clauses, types} = of_protocols(read)

    rows =
      for(name <- functions, do: {{:clauses, side, module, name}, clauses[name]}) ++
        for({name, {_, clauses}} <- kept, do: {{:clauses, side, module, name}, clauses}) ++
        for({name, {text, _}} <- kept, side == :new, do: {{:text, module, name}, text}) ++
        for({name, spec} <- read.specs, do: {{:spec, side, module, name}, spec}) ++
        for {name, type} <- types, do: {{:type, side, module, name}, type}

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

  # What `Sequent.Protocols` replaces when somebody asks for it. By then, all modules are known.
  defp of_protocols(read) do
    case Protocols.functions(read.clauses) do
      [] ->
        {read.clauses, read.types}

      late ->
        clauses =
          Enum.reduce(late, read.clauses, &Map.update!(&2, &1, fn c -> {:protocol, c} end))

        types =
          case read.types do
            %{{:t, 0} => {{:type, _, :term, []}, _, _} = whatever} = types ->
              %{types | {:t, 0} => {:protocol, whatever}}

            types ->
              types
          end

        {clauses, types}
    end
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
