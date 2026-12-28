defmodule Sequent.Index do
  @moduledoc """
  Tracks module dependencies and computes cache keys for incremental checks.

  A module reaches the modules that it names, and those that these name. Names in the code, in `@spec`s and in types all
  count, also inside constants. That is more than a module uses, so an answer may be looked for again without need. It is never
  taken for current when something below it changed.

  Three things need care:

    * Nobody names the implementation of a protocol. It runs only for its own type, so one for a struct of the project
      belongs to what this struct reaches. Every other one belongs to what every module reaches.
    * A program can put a name together while it runs. Sequent reads a call of such a module as an unknown, and never runs
      code that makes one. No answer depends on what is behind it.
    * Nobody names a model either, see `Sequent.Modelled`. A function that has one can be called inside of a package, so
      models belong to what every module reaches.

  What a module reaches is quickly known, but it is a lot. After an edit, most functions in the modules that reach the edited
  one are still not touched by it. So there is also a digest for each function, `@spec` and type, see `digest/2`.

  What is known about a module is kept in a `Sequent.Store` under the digest of its `.beam` file. A file that did not
  change is not read again.
  """

  alias Sequent.Contract
  alias Sequent.Library
  alias Sequent.Reader
  alias Sequent.Reads
  alias Sequent.Rows
  alias Sequent.Store

  @enforce_keys [:modules, :beams, :base, :implementations, :unnamed, :models, :project]
  defstruct [:modules, :beams, :base, :implementations, :unnamed, :models, :project, bindings: []]

  @typedoc """
  About one module: a digest of its `.beam` file, its source file, all atoms in its code, the type for which it implements a
  protocol, the functions that the standard library calls although no code names them, whether it says `use Sequent`,
  whether it has a `@requires`, why its code cannot be read if that is so, and its rows.
  """
  @type about :: %{
          digest: binary(),
          file: String.t() | nil,
          atoms: [atom()],
          implements: {:for, module() | nil, protocol :: module() | nil} | nil,
          unnamed: [Reader.name()],
          written: boolean(),
          requires: boolean(),
          problem: Reader.problem() | nil,
          rows: Rows.t()
        }

  @typedoc """
  The modules of the project, the contents of their `.beam` files, and a digest of all that does not belong to the project:
  packages, languages, and Sequent. `implementations` has the modules that implement a protocol. For a protocol of the project they are
  listed under its name, because only code that names it can call them. Those of all other protocols are listed under the struct
  that they are for, or under `nil` when that is not one of the project.
  `unnamed` has the functions that can run when a module is mentioned, and under `nil` those that can always run. `models` has
  the modules with functions that are read in place of others, see `Sequent.Modelled`. `project` is a digest of all modules.
  """
  @type t :: %__MODULE__{
          modules: %{module() => about()},
          beams: %{module() => binary()},
          base: binary(),
          implementations: %{(module() | nil) => [module()]},
          unnamed: %{(module() | nil) => [mfa()]},
          models: [module()],
          bindings: [{mfa(), mfa()}],
          project: binary()
        }

  @doc """
  Looks at the compiled modules of a project. `beams` are the contents of their files, and `folders` have the compiled packages.
  `models` are those of `Sequent.Program.new/1`.
  """
  @spec new([binary()], [Path.t()], Store.t() | nil, %{mfa() => mfa()}) :: t()
  def new(beams, folders, store, models \\ %{}) do
    found =
      beams
      |> Task.async_stream(&about(&1, store), timeout: :infinity)
      |> Enum.zip(beams)
      |> Enum.flat_map(fn {{:ok, found}, beam} ->
        for {module, about} <- found, do: {module, about, beam}
      end)

    modules = Map.new(found, fn {module, about, _} -> {module, about} end)

    implementations =
      for {module, %{implements: {:for, type, protocol}}} <- modules,
          do: {Enum.find([protocol, type], &is_map_key(modules, &1)), module}

    %__MODULE__{
      modules: modules,
      beams: Map.new(found, fn {module, _, beam} -> {module, beam} end),
      base: Store.key([base(folders), :erlang.term_to_binary(Enum.sort(models))]),
      implementations: Enum.group_by(implementations, &elem(&1, 0), &elem(&1, 1)),
      unnamed: unnamed(modules),
      bindings: Enum.sort(models),
      models: for({_, {module, _, _}} <- models, uniq: true, do: module),
      project:
        modules |> Enum.map(fn {_, about} -> about.digest end) |> Enum.sort() |> Store.key()
    }
  end

  # By the module that has to be mentioned. For an implementation that is its struct. The rows only list names that look like
  # those of Elixir modules.
  defp unnamed(modules) do
    functions =
      for {module, about} <- modules, {name, arity} <- about.unnamed do
        mentioned = if about.implements, do: elem(about.implements, 1), else: module

        listed? =
          is_map_key(modules, mentioned) and
            String.starts_with?(Atom.to_string(mentioned), "Elixir.")

        {if(listed?, do: mentioned), {module, name, arity}}
      end

    Enum.group_by(functions, &elem(&1, 0), &elem(&1, 1))
  end

  defp about(beam, store) do
    digest = Store.key(beam)
    key = Store.key(["module ", digest | own_code()])

    with :error <- Store.fetch_term(store, key),
         {:ok, read} <- Reader.beam(beam) do
      about = %{
        digest: digest,
        file: read.file,
        atoms: atoms(read),
        implements: implements(read.clauses[{:__impl__, 1}]),
        unnamed: unnamed_in(read, beam),
        written: Contract.written?(read),
        requires: Contract.requires?(read),
        problem: read.problem,
        rows: Rows.of(read)
      }

      Store.put_term(store, key, {read.module, about})
      [{read.module, about}]
    else
      {:ok, known} -> [known]
      {:error, _} -> []
    end
  end

  # Another version of Sequent can say something else about the same module.
  defp own_code do
    for module <- [__MODULE__, Contract, Library, Reader, Rows], do: module.module_info(:md5)
  end

  defp implements(nil), do: nil
  defp implements(clauses), do: {:for, said(clauses, :for), said(clauses, :protocol)}

  # `__impl__/1` says for which type a module implements which protocol.
  defp said(clauses, what) do
    Enum.find_value(clauses, fn {_, arguments, _, body} ->
      if arguments == [what] and is_atom(body), do: body
    end)
  end

  # Functions of the standard library that count as pure can call these.
  @behaviours [Access, Calendar, Calendar.TimeZoneDatabase, Exception]
  @always [__struct__: 0, __struct__: 1, compare: 2]

  defp unnamed_in(read, beam) do
    callbacks =
      if clauses = read.clauses[{:__impl__, 1}] do
        protocol = said(clauses, :protocol)

        if protocol == nil or Library.standard?(protocol),
          do: Enum.to_list(read.exports),
          else: []
      else
        {:ok, {_, [attributes: attributes]}} = :beam_lib.chunks(beam, [:attributes])

        for {:behaviour, behaviours} <- attributes,
            behaviour <- behaviours,
            behaviour in @behaviours,
            callback <- behaviour.behaviour_info(:callbacks),
            do: callback
      end

    for name <- Enum.uniq(callbacks ++ @always), is_map_key(read.clauses, name), do: name
  end

  # The digest says when a module changed. This is only about names, so what holds them does not matter.
  defp atoms(read) do
    {read.clauses, read.specs, read.types} |> collect(%{}) |> Map.keys() |> Enum.sort()
  end

  defp collect(atom, found) when is_atom(atom), do: Map.put(found, atom, true)
  defp collect([head | tail], found), do: collect(tail, collect(head, found))
  defp collect(tuple, found) when is_tuple(tuple), do: tuple |> Tuple.to_list() |> collect(found)
  defp collect(map, found) when is_map(map), do: map |> :maps.to_list() |> collect(found)
  defp collect(_, found), do: found

  @doc "A digest of all that an answer depends on and that is not code of the project. `folders` have the compiled packages."
  @spec base([Path.t()]) :: binary()
  def base(folders) do
    own = Application.app_dir(:sequent, "ebin")

    files =
      [own | folders]
      |> Enum.uniq()
      |> Task.async_stream(&folder/1, timeout: :infinity)
      |> Enum.map(fn {:ok, digest} -> digest end)
      |> Enum.sort()

    languages = for app <- [:elixir, :stdlib, :kernel], do: Application.spec(app, :vsn)
    vm = for item <- [:version, :otp_release, :system_architecture], do: :erlang.system_info(item)
    Store.key(:erlang.term_to_binary({files, languages, vm, System.build_info()}))
  end

  defp folder(folder) do
    files = folder |> Path.join("*.beam") |> Path.wildcard() |> Enum.sort()
    Store.key(for file <- files, do: [Path.basename(file), 0, Store.key(File.read!(file))])
  end

  @doc "The modules of the project that these can reach, themselves included, in alphabetical order."
  @spec reach(t(), [module()]) :: [module()]
  def reach(index, modules),
    do: reach(index, modules ++ index.models ++ Map.get(index.implementations, nil, []), %{})

  defp reach(_, [], seen), do: seen |> Map.keys() |> Enum.sort()

  defp reach(index, [module | rest], seen) do
    if is_map_key(seen, module) or not is_map_key(index.modules, module) do
      reach(index, rest, seen)
    else
      named = for atom <- index.modules[module].atoms, is_map_key(index.modules, atom), do: atom
      implementations = Map.get(index.implementations, module, [])
      reach(index, implementations ++ named ++ rest, Map.put(seen, module, true))
    end
  end

  @doc """
  A digest of one thing that was read, or what else there is to say about it. Two versions in which it is equal are the same
  there, apart from positions.
  """
  @spec digest(t(), Reads.read()) :: term()
  def digest(index, {:own, module, _}), do: is_map_key(index.modules, module)
  def digest(index, {:project, _, _}), do: index.project
  def digest(index, {:with_public, _, name}), do: with_public(index, name)

  def digest(index, {kind, module, name}) do
    case {index.modules, kind} do
      {%{^module => about}, :all} -> about.digest
      {%{^module => about}, :defined} -> is_map_key(about.rows, {:clauses, name})
      {%{^module => %{rows: %{{^kind, ^name} => {digest, _, _}}}}, _} -> digest
      {%{^module => _}, _} -> :missing
      _ -> :foreign
    end
  end

  @doc "The modules that have a public function of this name, in alphabetical order."
  @spec with_public(t(), Reader.name()) :: [module()]
  def with_public(index, name) do
    Enum.sort(
      for {module, %{rows: rows}} <- index.modules, is_map_key(rows, {:public, name}), do: module
    )
  end

  @doc "The lines of something that was read, in the order of the code."
  @spec lines(t(), Reads.read()) :: [non_neg_integer()]
  def lines(index, read), do: elem(row(index, read), 1)

  @doc "The functions that can run because something was read, although it does not name them."
  @spec unnamed(t(), Reads.read() | :always) :: [mfa()]
  def unnamed(index, :always), do: Map.get(index.unnamed, nil, [])

  def unnamed(index, read) do
    for name <- elem(row(index, read), 2),
        function <- Map.get(index.unnamed, name, []),
        do: function
  end

  defp row(index, {kind, module, name}) do
    case index.modules do
      %{^module => %{rows: %{{^kind, ^name} => row}}} -> row
      _ -> {nil, [], []}
    end
  end

  @doc """
  A digest of everything that an answer about a module can depend on, as far as it is code. `question` is what else it
  depends on, such as the options.
  """
  @spec key(t(), module(), term()) :: Store.key()
  def key(index, module, question) do
    reached =
      for name <- reach(index, [module]), do: {name, index.modules[name].digest}

    Store.key(:erlang.term_to_binary({:about, question, module, reached, index.base}))
  end

  @doc "A digest of a question, and of all that an answer depends on and that is not code of the project."
  @spec key(t(), term()) :: Store.key()
  def key(index, question),
    do: Store.key(:erlang.term_to_binary({:one, question, index.base}))
end
