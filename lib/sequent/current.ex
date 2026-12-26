defmodule Sequent.Current do
  @moduledoc """
  The current version of a project, with what earlier runs found out about it.

  The command and `Sequent.ExUnit` both ask here, so they give the same answers and share what is kept.
  """

  alias Sequent.Answer
  alias Sequent.Check
  alias Sequent.Index
  alias Sequent.Kept
  alias Sequent.Message
  alias Sequent.Modelled
  alias Sequent.Peer
  alias Sequent.Program
  alias Sequent.Project
  alias Sequent.Reader
  alias Sequent.Revision
  alias Sequent.Settings
  alias Sequent.Spare
  alias Sequent.Specs
  alias Sequent.Store
  alias Sequent.Sweep
  alias Sequent.Unhandled

  @enforce_keys [:project, :options, :store, :index, :program]
  defstruct [:project, :options, :store, :index, :program]

  @type t :: %__MODULE__{
          project: Project.t(),
          options: keyword(),
          store: Store.t() | nil,
          index: Index.t(),
          program: Program.t()
        }

  @typedoc """
  What to do with answers before all of them are there. `kept` gets those of earlier runs, and `new` each new one.
  """
  @type watcher :: %{kept: ([Answer.t()] -> term()), new: (Answer.t() -> term())}

  @doc """
  Reads the project for as long as a function runs.

  Options: `:runs` and `:jobs`, as for the command, `:models`, as in `Sequent.Settings`, and `:fresh`. With `fresh: true` nothing from earlier runs is used, and
  nothing is kept. `:spare` is a `Sequent.Spare` from which the second VM is taken.
  """
  @spec open(Project.t(), keyword(), (t() -> result)) :: result when result: term()
  def open(project, options, fun) do
    with_store(project, options, fn store ->
      models = options |> Keyword.get(:models, []) |> Modelled.by_function()
      index = project.beams |> Revision.read() |> Index.new(project.libraries, store, models)
      program = Program.new(index: index, models: models)

      fun.(%__MODULE__{
        project: project,
        options: options,
        store: store,
        index: index,
        program: program
      })
    end)
  end

  @doc "The same for a store alone."
  @spec with_store(Project.t(), keyword(), (Store.t() | nil -> result)) :: result
        when result: term()
  def with_store(project, options, fun) do
    if options[:fresh] do
      fun.(nil)
    else
      store = Store.open(project.answers)
      result = fun.(store)
      # A folder that cannot be written to costs time in the next run, and nothing else.
      _ = Store.save(store)
      result
    end
  end

  @doc "The modules in some source files, or in all of them when none is named, for which `which?` says yes."
  @spec modules(t(), [Path.t()], (Index.about() -> boolean())) :: [module()]
  def modules(current, files, which?) do
    for {module, about} <- Enum.sort(current.index.modules),
        which?.(about) and (files == [] or about.file in files),
        do: module
  end

  @typedoc "A module of the project that was written in Elixir and cannot be read, its source file, and why."
  @type unread :: {module(), Path.t() | nil, Reader.problem()}

  @doc """
  The modules of some source files, or of all, about which nothing can be said, because their code is not in the compiled file. If there is
  a contract in one, nobody would notice otherwise.
  """
  @spec unread(t(), [Path.t()]) :: [unread()]
  def unread(current, files) do
    for {module, %{problem: problem}} <- Enum.sort(current.index.modules),
        problem not in [nil, :native, :not_elixir],
        file = source(current.index.beams[module], current.project.root),
        files == [] or file in files,
        do: {module, file, problem}
  end

  defp source(beam, root) do
    with {:ok, {_, [compile_info: info]}} <- :beam_lib.chunks(beam, [:compile_info]),
         [_ | _] = source <- info[:source],
         do: source |> List.to_string() |> Path.relative_to(root),
         else: (_ -> nil)
  end

  @doc "Answers what is written in some modules, in the order of the source."
  @spec check(t(), [module()], watcher() | nil) ::
          {:ok, [Answer.t()]} | {:error, Project.stop() | String.t()}
  def check(current, modules, watcher \\ nil) do
    answers(current, {:check, modules}, watcher, fn missing, settings ->
      Check.run(current.program, missing, [{:around, around(current.index, missing)} | settings])
    end)
  end

  @doc "Answers what can be asked with nothing written, in the order of the source."
  @spec sweep(t(), [module()], watcher() | nil) ::
          {:ok, [Answer.t()]} | {:error, Project.stop() | String.t()}
  def sweep(current, modules, watcher \\ nil) do
    answers(current, {:sweep, modules}, watcher, fn missing, settings ->
      Sweep.run(current.program, Sweep.functions(current.program, missing), settings)
    end)
  end

  @doc """
  The functions with a model, and what came of running both. This is done once, and before there is any answer.
  """
  @spec models(t()) ::
          {:ok, [{Modelled.entry(), Modelled.found()}]} | {:error, Project.stop() | String.t()}
  def models(current) do
    entries = Keyword.get(current.options, :models, [])

    with :error <- Program.recall(current.program, :models),
         nil <- Modelled.missing(current.program, entries),
         {:ok, found} <- compare(current, entries) do
      models = Enum.zip(entries, found)
      Program.put(current.program, :models, models)
      {:ok, models}
    else
      {:ok, models} ->
        {:ok, models}

      {%{line: line}, function} ->
        {:error,
         "#{Settings.file_name()}:#{line}: there is no public function #{Message.function(function)}."}

      {:error, _} = error ->
        error
    end
  end

  defp compare(_, []), do: {:ok, []}

  # The second VM is started only when something about these functions changed.
  defp compare(current, entries) do
    modules =
      for %{function: {a, _, _}, model: {b, _, _}} <- entries, module <- [a, b], do: module

    keys = Enum.map(modules, &Index.key(current.index, &1, :modelled))
    question = {:modelled, current.options[:runs], entries, keys}

    Kept.all(current.store, question, fn ->
      with_code(current, [], &Modelled.compare(current.program, entries, &1))
    end)
  end

  # An answer that leans on a wrong model is none.
  defp without_wrong_models(models) do
    wrong =
      for {%{function: function, model: model}, {:differ, _}} <- models,
          do: {:model, function, model}

    &Specs.without_refuted(&1, fn assumption -> assumption in wrong end)
  end

  @doc "The calls in these modules whose caller has no clause for something that can come back, and the errors that get lost."
  @spec unhandled(t(), [module()]) :: {:ok, [Unhandled.t()]} | {:error, term()}
  def unhandled(current, modules) do
    settings = [{:store, current.store} | Keyword.take(current.options, [:jobs])]

    ask = fn missing ->
      with {:ok, places} <- Unhandled.find(current.program, missing, settings) do
        found = Enum.group_by(places, &elem(&1.function, 0))
        {:ok, Map.new(missing, &{&1, Map.get(found, &1, [])})}
      end
    end

    with {:ok, found} <-
           Kept.run(current.index, current.store, {:unhandled, modules}, fn _ -> :ok end, ask) do
      places = found |> Map.values() |> Enum.concat()
      {:ok, Enum.sort_by(places, &{&1.file, &1.line, &1.function})}
    end
  end

  # What the functions of these modules ensure can help with a proof.
  defp around(index, modules) do
    for module <- index |> Index.reach(modules) |> Enum.sort(),
        index.modules[module].written and module not in modules,
        do: module
  end

  # Only modules about which something can have changed are looked at again.
  defp answers(current, question, watcher, ask) do
    with {:ok, models} <- models(current) do
      right = without_wrong_models(models)
      in_order = fn found -> found |> in_order() |> Enum.map(right) end
      known = fn found -> if watcher, do: found |> in_order.() |> watcher.kept.() end
      extra = if watcher, do: [on_answer: &watcher.new.(right.(&1))], else: []

      with {:ok, found} <- found(current, question, {known, extra}, ask),
           do: {:ok, in_order.(found)}
    end
  end

  defp found(current, {kind, modules}, {known, extra}, ask) do
    fresh = fn missing ->
      with_code(current, extra, &(ask.(missing, &1) |> by_module(missing)))
    end

    Kept.run(
      current.index,
      current.store,
      {{kind, current.options[:runs]}, modules},
      known,
      fresh
    )
  end

  # Runs something for which the code of the project has to be there.
  defp with_code(current, extra, fun) do
    start = fn ->
      if spare = current.options[:spare],
        do: Spare.take(spare),
        else: Peer.start(paths(current.project))
    end

    Project.with_peer(start, fn peer ->
      settings = Keyword.take(current.options, [:runs, :jobs])
      fun.([peer: peer, store: current.store] ++ extra ++ settings)
    end)
  end

  @doc "The folders with the compiled code of the project and of its packages."
  @spec paths(Project.t()) :: [Path.t()]
  def paths(project),
    do: (project.beams |> Enum.map(&Path.dirname/1) |> Enum.uniq()) ++ project.libraries

  defp by_module({:ok, answers}, modules) do
    found = Enum.group_by(answers, fn %{claim: {_, {module, _, _}}} -> module end)
    {:ok, Map.new(modules, &{&1, Map.get(found, &1, [])})}
  end

  defp by_module(error, _), do: error

  defp in_order(found),
    do: found |> Map.values() |> Enum.concat() |> Enum.sort_by(&{&1.file, &1.line, &1.claim})

  @doc "The calls of functions with a `@requires` in these modules that nobody looks at."
  @spec unchecked(t(), [module()]) :: {:ok, [{mfa(), mfa()}]} | {:error, term()}
  def unchecked(current, modules) do
    index = current.index
    with_requires = for module <- modules, index.modules[module].requires, do: module

    callers =
      for {module, about} <- index.modules,
          Enum.any?(with_requires, &(&1 in about.atoms)),
          do: module

    ask = fn missing -> {:ok, Map.new(missing, &{&1, Check.unchecked(current.program, [&1])})} end

    with {:ok, found} <-
           Kept.run(index, current.store, {:unchecked, callers}, fn _ -> :ok end, ask) do
      calls = found |> Enum.sort() |> Enum.flat_map(&elem(&1, 1))
      {:ok, Enum.filter(calls, fn {_, {module, _, _}} -> module in modules end)}
    end
  end
end
