defmodule Sequent.Command do
  @moduledoc """
  What `mix sequent` does, apart from being a Mix task.

  `run/2` returns the exit code and leaves the VM running, so it can be used from other tools.
  """

  alias Sequent.Against
  alias Sequent.Against.Changes
  alias Sequent.Check
  alias Sequent.Engine
  alias Sequent.Index
  alias Sequent.Kept
  alias Sequent.Peer
  alias Sequent.Program
  alias Sequent.Reader
  alias Sequent.Report
  alias Sequent.Revision
  alias Sequent.Store
  alias Sequent.Sweep

  @switches [
    against: :string,
    exact: :boolean,
    current_packages: :boolean,
    allow: :keep,
    sweep: :boolean,
    strict: :boolean,
    all: :boolean,
    fresh: :boolean,
    runs: :integer,
    jobs: :integer,
    format: :string
  ]

  @allowable ["proved_if", "proved_if_returns", "unknown"]

  @type output :: (iodata() -> term())
  @type code :: 0..3

  @doc """
  Runs with the arguments of the command line.

  `write` gets what belongs to standard output, and `warn` what belongs to standard error.
  """
  @spec run([String.t()], output(), output()) :: code()
  def run(arguments, write, warn) do
    with {:ok, options, files} <- parse(arguments),
         :ok <- ready(),
         {:ok, project} <- project() do
      cond do
        options[:against] -> against(project, options, files, write)
        options[:sweep] -> sweep(project, options, files, write)
        true -> check(project, options, files, write)
      end
    end
    |> case do
      {:error, message} ->
        warn.(["aborted    ", message, "\n"])
        3

      code ->
        code
    end
  end

  # -- Arguments ---------------------------------------------------------------------------------

  @doc """
  Reads the arguments.

      iex> Sequent.Command.parse(["--against", "main", "--allow", "open", "lib/a.ex"])
      {:ok, [against: "main", allow: "open"], ["lib/a.ex"]}
      iex> {:error, message} = Sequent.Command.parse(["--agianst", "main"])
      iex> message
      "Unknown or incomplete option --agianst. See `mix help sequent`."
  """
  @spec parse([String.t()]) :: {:ok, keyword(), [String.t()]} | {:error, String.t()}
  def parse(arguments) do
    {options, files, invalid} = OptionParser.parse(arguments, strict: @switches)

    case mistake(options, invalid) do
      nil -> {:ok, options, files}
      message -> {:error, message}
    end
  end

  defp mistake(_, [{option, _} | _]),
    do: "Unknown or incomplete option #{option}. See `mix help sequent`."

  defp mistake(options, []) do
    allowable = if options[:against], do: ["open", "same_if"], else: @allowable

    cond do
      options[:against] != nil and options[:sweep] == true ->
        "Give either --against REVISION or --sweep, and not both. See `mix help sequent`."

      Keyword.get_values(options, :allow) -- allowable != [] ->
        "--allow takes #{Enum.map_join(allowable, " or ", &"`#{&1}`")} here, each of them once."

      options[:format] not in [nil, "json"] ->
        "--format takes `json`."

      Enum.any?([:runs, :jobs], &(is_integer(options[&1]) and options[&1] < 1)) ->
        "--runs and --jobs take a number above 0."

      true ->
        nil
    end
  end

  # -- The project -------------------------------------------------------------------------------

  defp ready do
    case Engine.ready() do
      :ok ->
        :ok

      {:error, {:missing, program}} ->
        {:error, "#{program} is not installed. Run `mix sequent.setup` once."}

      {:error, {:wrong_digest, _, path}} ->
        {:error, "#{path} is not the build that Sequent expects. Run `mix sequent.setup`."}

      {:error, {:unsupported_system, system}} ->
        {:error, "There is no build of the prover for #{system}."}
    end
  end

  # An umbrella is one program: a function in one application can call an edited one in another.
  defp project do
    if Mix.Project.get() do
      Mix.Task.run("compile")
      config = Mix.Project.config()
      build = Mix.Project.build_path()
      umbrella = Mix.Project.apps_paths()
      own = if umbrella, do: Map.keys(umbrella), else: [config[:app]]
      paths = Mix.Project.deps_paths()
      packages = Map.keys(paths) -- own
      scms = Mix.Project.deps_scms()

      {:ok,
       %{
         root: File.cwd!(),
         lockfile: Path.expand(config[:lockfile]),
         answers: build |> Path.dirname() |> Path.join("sequent/answers"),
         build: build,
         deps: Mix.Project.deps_path(),
         packages: packages,
         local:
           for(name <- packages, scms[name] == Mix.SCM.Path, into: %{}, do: {name, paths[name]}),
         # This only runs inside Mix.
         # credo:disable-for-next-line Credo.Check.Warning.MixEnv
         env: Mix.env(),
         beams:
           Enum.flat_map(
             own,
             &Path.wildcard(Path.join([build, "lib", "#{&1}", "ebin", "*.beam"]))
           ),
         libraries:
           packages
           |> Enum.map(&Path.join([build, "lib", "#{&1}", "ebin"]))
           |> Enum.filter(&File.dir?/1)
       }}
    else
      {:error, "There is no mix.exs in this folder."}
    end
  end

  # -- Two versions ------------------------------------------------------------------------------

  defp against(project, options, files, write) do
    with {:ok, commit} <-
           explain(Revision.commit(project.root, options[:against], options[:exact] == true)),
         {:ok, old} <-
           explain(
             Revision.beams(project, commit, current_packages: options[:current_packages] == true)
           ) do
      new = Revision.read(project.beams)
      program = Program.new(new: new, old: old, own: names(new ++ old))
      changes = program |> Changes.list() |> only(program, files)

      with {:ok, answers} <- compared(program, project, changes, new, old, options) do
        if options[:format] == "json",
          do:
            write.([
              Report.json_changes(program, changes),
              Enum.map(answers, &Report.json(program, &1))
            ]),
          else: write.(Report.against(program, changes, answers))

        against_code(changes, answers, Keyword.get_values(options, :allow))
      end
    end
  end

  defp compared(_, _, %{edited: []}, _, _, _), do: {:ok, []}

  defp compared(program, project, changes, new, old, options) do
    peer_options = [new: new, old: old, changed: Changes.modules(program)]

    with_store(project, options, fn store ->
      question = {:against, options[:runs], changes.edited}
      versions = for side <- [new, old], do: Enum.map(side, &Store.key/1)

      Kept.all(store, {question, versions, Index.base(project.libraries)}, fn ->
        with_peer(project.libraries, peer_options, fn peer ->
          settings = [peer: peer, store: store] ++ Keyword.take(options, [:runs, :jobs])
          Against.run(program, changes.edited, settings)
        end)
      end)
    end)
  end

  defp only(changes, _, []), do: changes

  defp only(changes, program, files) do
    here? = fn module ->
      Enum.any?([:new, :old], &(Program.file(program, &1, module) in files))
    end

    Map.new(changes, fn
      {:unreadable, modules} -> {:unreadable, Enum.filter(modules, here?)}
      {kind, functions} -> {kind, Enum.filter(functions, &here?.(elem(&1, 0)))}
    end)
  end

  @doc """
  The exit code for a comparison.

      iex> nothing = %{edited: [], added: [], removed: [], specs: [], unreadable: []}
      iex> Sequent.Command.against_code(nothing, [], [])
      0
      iex> Sequent.Command.against_code(%{nothing | unreadable: [:a]}, [], [])
      2
      iex> Sequent.Command.against_code(%{nothing | unreadable: [:a]}, [], ["open"])
      0
  """
  @spec against_code(Changes.t(), [Sequent.Answer.t()], [String.t()]) :: code()
  def against_code(changes, answers, allowed) do
    names = Enum.map(answers, &Report.name/1)
    names = if changes.removed == [], do: names, else: [:different | names]
    names = if changes.unreadable == [], do: names, else: [:open | names]

    cond do
      :different in names -> 1
      :aborted in names -> 3
      Enum.any?(names, &(&1 in [:open, :same_if] and Atom.to_string(&1) not in allowed)) -> 2
      true -> 0
    end
  end

  defp explain({:error, {:git, message}}), do: {:error, message <> "."}

  defp explain({:error, {:deps_changed, names}}) do
    {:error,
     """
     mix.lock changed for #{Enum.join(names, ", ")}.
       The earlier version would run with other packages than it was written for. Compare with a commit after that
       change, or add --current-packages to compare both versions with the packages of today.
     """
     |> String.trim_trailing()}
  end

  defp explain({:error, {:local_changed, names}}) do
    {:error,
     "#{Enum.join(names, ", ")} changed too. It lies in the same repository, but belongs to another project.\n" <>
       "  Compare it on its own, or run this in the umbrella project that contains both."}
  end

  defp explain({:error, {:compile, output}}) do
    {:error, ["The earlier version does not compile.\n\n", first_error(output)]}
  end

  defp explain(result), do: result

  # Everything from the first error on, but not more than fits on a screen.
  defp first_error(output) do
    lines = String.split(output, "\n")
    start = Enum.find_index(lines, &(&1 =~ ~r/^\s*(error:|\*\* \(|== Compilation error)/)) || 0
    lines |> Enum.drop(start) |> Enum.take(20) |> Enum.map_intersperse("\n", &("  " <> &1))
  end

  # -- One version -------------------------------------------------------------------------------

  defp sweep(project, options, files, write) do
    one_version(project, options, fn run ->
      modules = chosen(run.index, files, fn _ -> true end)

      ask = fn missing, settings ->
        Sweep.run(run.program, Sweep.functions(run.program, missing), settings)
      end

      show = shown(run, write, &(options[:all] == true or &1.verdict in [:refuted, :aborted]))

      with {:ok, answers} <- answers(run, {:sweep, modules}, ask, show) do
        if not json?(options), do: write.(Report.summary(answers))
        if options[:strict], do: strict_code(answers, []), else: 0
      end
    end)
  end

  defp check(project, options, files, write) do
    one_version(project, options, fn run ->
      case chosen(run.index, files, & &1.written) do
        [] ->
          write.([
            "Nothing is written yet: no module says `use Sequent`.\n",
            "`mix sequent --sweep` shows what holds without that, and `mix sequent --against main` what an edit changed.\n"
          ])

          0

        modules ->
          check_modules(run, modules, write)
      end
    end)
  end

  defp check_modules(%{options: options} = run, modules, write) do
    show = shown(run, write, &(options[:all] == true or &1.verdict != :proved))

    ask = fn missing, settings ->
      Check.run(run.program, missing, [{:around, around(run.index, missing)} | settings])
    end

    with {:ok, answers} <- answers(run, {:check, modules}, ask, show),
         {:ok, unchecked} <- unchecked(run, modules) do
      if not json?(options), do: write.([Report.summary(answers), Report.unchecked(unchecked)])
      strict_code(answers, Keyword.get_values(options, :allow))
    end
  end

  # Everything that a check of one version needs.
  defp one_version(project, options, fun) do
    with_store(project, options, fn store ->
      index = project.beams |> Revision.read() |> Index.new(project.libraries, store)
      program = Program.new(files: index.beams, own: Map.keys(index.modules))
      fun.(%{project: project, options: options, store: store, index: index, program: program})
    end)
  end

  defp json?(options), do: options[:format] == "json"

  defp chosen(index, files, which?) do
    for {module, about} <- Enum.sort(index.modules),
        which?.(about) and (files == [] or about.file in files),
        do: module
  end

  # What the functions of these modules ensure can help with a proof.
  defp around(index, modules) do
    for module <- index |> Index.reach(modules) |> Enum.sort(),
        index.modules[module].written and module not in modules,
        do: module
  end

  # Writes one answer, when it is one that is shown.
  defp shown(run, write, shown?) do
    if json?(run.options),
      do: &write.(Report.json(run.program, &1)),
      else: fn answer -> if shown?.(answer), do: write.(Report.claim(run.program, answer)) end
  end

  # Only modules about which something can have changed are looked at again. In a terminal, results show as they arrive.
  # Elsewhere they keep the order of the source.
  defp answers(run, {kind, modules}, ask, show) do
    live? = IO.ANSI.enabled?() and not json?(run.options)
    known = fn found -> if live?, do: found |> in_order() |> Enum.each(show) end
    extra = if live?, do: [on_answer: show], else: []
    fresh = fn missing -> with_code(run, extra, &(ask.(missing, &1) |> by_module(missing))) end
    question = {{kind, run.options[:runs]}, modules}

    with {:ok, found} <- Kept.run(run.index, run.store, question, known, fresh) do
      answers = in_order(found)
      if not live?, do: Enum.each(answers, show)
      {:ok, answers}
    end
  end

  # Runs something for which the code of the project has to be there.
  defp with_code(run, extra, fun) do
    paths = run.project.beams |> Enum.map(&Path.dirname/1) |> Enum.uniq()

    with_peer(paths ++ run.project.libraries, [], fn peer ->
      settings = Keyword.take(run.options, [:runs, :jobs])
      fun.([peer: peer, store: run.store] ++ extra ++ settings)
    end)
  end

  defp by_module({:ok, answers}, modules) do
    found = Enum.group_by(answers, fn %{claim: {_, {module, _, _}}} -> module end)
    {:ok, Map.new(modules, &{&1, Map.get(found, &1, [])})}
  end

  defp by_module(error, _), do: error

  defp in_order(found),
    do: found |> Map.values() |> Enum.concat() |> Enum.sort_by(&{&1.file, &1.line, &1.claim})

  # The calls of functions with a `@requires` in these modules that nobody looks at.
  defp unchecked(run, modules) do
    with_requires = for module <- modules, run.index.modules[module].requires, do: module

    callers =
      for {module, about} <- run.index.modules,
          Enum.any?(with_requires, &(&1 in about.atoms)),
          do: module

    ask = fn missing -> {:ok, Map.new(missing, &{&1, Check.unchecked(run.program, [&1])})} end

    with {:ok, found} <-
           Kept.run(run.index, run.store, {:unchecked, callers}, fn _ -> :ok end, ask) do
      calls = found |> Enum.sort() |> Enum.flat_map(&elem(&1, 1))
      {:ok, Enum.filter(calls, fn {_, {module, _, _}} -> module in modules end)}
    end
  end

  @doc """
  The exit code for answers about one version.

      iex> answers = for verdict <- [:proved, :proved_if], do: %Sequent.Answer{claim: {:law, {A, :b, 0}}, verdict: verdict}
      iex> {Sequent.Command.strict_code(answers, []), Sequent.Command.strict_code(answers, ["proved_if"])}
      {2, 0}
  """
  @spec strict_code([Sequent.Answer.t()], [String.t()]) :: code()
  def strict_code(answers, allowed) do
    verdicts = Enum.map(answers, & &1.verdict)

    cond do
      :refuted in verdicts -> 1
      :aborted in verdicts -> 3
      Enum.any?(verdicts, &(&1 != :proved and Atom.to_string(&1) not in allowed)) -> 2
      true -> 0
    end
  end

  # -- Shared ------------------------------------------------------------------------------------

  # With `--fresh` nothing from earlier runs is used, and nothing is kept.
  defp with_store(project, options, fun) do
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

  defp with_peer(paths, options, fun) do
    case Peer.start(paths, options) do
      {:ok, peer} ->
        try do
          with {:error, problem} <- fun.(peer), do: {:error, inspect(problem)}
        after
          Peer.stop(peer)
        end

      {:error, problem} ->
        {:error, "The second VM did not start: #{inspect(problem)}"}
    end
  end

  defp names(binaries),
    do:
      for(
        binary <- binaries,
        {:ok, module} <- [Reader.beam(binary)],
        uniq: true,
        do: module.module
      )
end
