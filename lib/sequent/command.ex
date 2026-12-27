defmodule Sequent.Command do
  @moduledoc """
  Parses `mix sequent` arguments, runs checks and selects the exit code.

  `run/3` takes separate output and error callbacks and leaves the VM running.
  """

  alias Sequent.Against
  alias Sequent.Against.Changes
  alias Sequent.Answer
  alias Sequent.Cache
  alias Sequent.Current
  alias Sequent.Index
  alias Sequent.Peer
  alias Sequent.Peer.Standby
  alias Sequent.Program
  alias Sequent.Project
  alias Sequent.Reader
  alias Sequent.Report
  alias Sequent.Revision
  alias Sequent.Settings
  alias Sequent.Store
  alias Sequent.Trial
  alias Sequent.Watch

  @switches [
    against: :string,
    exact: :boolean,
    current_packages: :boolean,
    allow: :keep,
    sweep: :boolean,
    explain: :string,
    watch: :boolean,
    strict: :boolean,
    lost_errors: :boolean,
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
    case alone(fn -> run_here(arguments, write, warn) end) do
      {:ok, code} ->
        code

      {:error, reason} ->
        message = [
          "Sequent itself failed. This says nothing about your code, and it is worth a report:\n",
          reason
        ]

        stopped(arguments, write, warn, {:internal, message})
    end
  end

  # In a process of its own, so that a mistake in Sequent ends there. A VM that ends with an error has exit code 1, and that would
  # mean that something in the project is wrong.
  defp alone(fun) do
    {me, answer} = {self(), make_ref()}

    {_, monitor} =
      spawn_monitor(fn ->
        result =
          try do
            {:ok, fun.()}
          catch
            kind, reason -> {:error, Exception.format(kind, reason, __STACKTRACE__)}
          end

        send(me, {answer, result})
      end)

    receive do
      {^answer, result} ->
        Process.demonitor(monitor, [:flush])
        result

      {:DOWN, ^monitor, :process, _, reason} ->
        {:error, Exception.format_exit(reason)}
    end
  end

  defp run_here(arguments, write, warn) do
    with {:ok, options, files} <- parse(arguments),
         :ok <- Project.ready(),
         mode = if(options[:fresh], do: :force, else: :checked),
         {:ok, project} <- Project.current(json?(options), mode),
         {:ok, settings} <- Settings.read(project.root) do
      options = Enum.map(settings.allow, &{:allow, &1}) ++ options

      asked = %{
        options: options,
        files: files,
        settings: settings,
        changed: [],
        write: write,
        warn: warn
      }

      cond do
        options[:against] -> against(project, asked)
        options[:explain] -> explain_claims(project, asked)
        options[:watch] -> watch(project, asked)
        true -> with {:ok, code, _} <- one_version(project, asked, %{}), do: code
      end
    end
    |> case do
      {:error, problem} -> stopped(arguments, write, warn, problem)
      code -> code
    end
  end

  defp stopped(arguments, write, warn, problem) do
    {kind, message} = Project.stop(problem)
    warn.(["aborted    ", message, "\n"])

    # The arguments themselves can be what is wrong.
    if "json" in arguments or "--format=json" in arguments,
      do: write.(Report.json_stopped(kind, message))

    3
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
    given = fn names -> Enum.count(names, &(options[&1] not in [nil, false])) end

    mistakes = [
      {given.([:against, :sweep, :explain]) > 1,
       "Give one of --against REVISION, --sweep and --explain NAME. See `mix help sequent`."},
      {given.([:watch]) == 1 and given.([:against, :explain, :format]) > 0,
       "--watch goes alone or with --sweep. See `mix help sequent`."},
      {given.([:lost_errors]) == 1 and given.([:sweep]) == 0, "--lost-errors goes with --sweep."},
      {Keyword.get_values(options, :allow) -- allowable != [],
       "--allow takes #{Enum.map_join(allowable, " or ", &"`#{&1}`")} here, each of them once."},
      {options[:format] not in [nil, "json"], "--format takes `json`."},
      {Enum.any?([:runs, :jobs], &(is_integer(options[&1]) and options[&1] < 1)),
       "--runs and --jobs take a number above 0."}
    ]

    Enum.find_value(mistakes, fn {made?, message} -> if made?, do: message end)
  end

  # -- Two versions ------------------------------------------------------------------------------

  defp against(project, %{options: options, files: files, write: write} = asked) do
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
        code = against_code(changes, answers, Keyword.get_values(options, :allow))

        if json?(options),
          do:
            write.([
              Report.json_changes(program, changes),
              Enum.map(answers, &Report.json(program, &1)),
              closing(project, asked, answers, %{question: :against, commit: commit}, code)
            ]),
          else: write.([Report.against(program, changes, answers), Report.engines(answers)])

        code
      end
    end
  end

  defp compared(_, _, %{edited: []}, _, _, _), do: {:ok, []}

  defp compared(program, project, changes, new, old, options) do
    peer_options = [new: new, old: old, changed: Changes.modules(program)]

    Current.with_store(project, options, fn store ->
      question = {:against, options[:runs], changes.edited}
      versions = for side <- [new, old], do: Enum.map(side, &Store.key/1)

      Cache.all(store, {question, versions, Index.base(project.libraries)}, fn ->
        Project.with_peer(fn -> Peer.start(project.libraries, peer_options) end, fn peer ->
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
    message = """
    mix.lock changed for #{Enum.join(names, ", ")}.
      The earlier version would run with other packages than it was written for. Compare with a commit after that
      change, or add --current-packages to compare both versions with the packages of today.
    """

    {:error, {:deps_changed, String.trim_trailing(message)}}
  end

  defp explain({:error, {:local_changed, names}}) do
    {:error,
     {:deps_changed,
      "#{Enum.join(names, ", ")} changed too. It lies in the same repository, but belongs to another project.\n" <>
        "  Compare it on its own, or run this in the umbrella project that contains both."}}
  end

  defp explain({:error, {:compile, output}}) do
    {:error, {:compile, ["The earlier version does not compile.\n\n", first_error(output)]}}
  end

  defp explain(result), do: result

  # Everything from the first error on, but not more than fits on a screen.
  defp first_error(output) do
    lines = String.split(output, "\n")
    start = Enum.find_index(lines, &(&1 =~ ~r/^\s*(error:|\*\* \(|== Compilation error)/)) || 0
    lines |> Enum.drop(start) |> Enum.take(20) |> Enum.map_intersperse("\n", &("  " <> &1))
  end

  # -- One version -------------------------------------------------------------------------------

  # `before` has the answers of the round before, when the project is watched. Then only what is new is shown, and what is wrong.
  # The third part of the result has the answers of this one.
  defp one_version(project, asked, before) do
    open(project, asked, fn current ->
      if asked.options[:sweep],
        do: sweep(current, asked, before),
        else: check(current, asked, before)
    end)
  end

  defp open(project, asked, fun),
    do: Current.open(project, [{:models, asked.settings.models} | asked.options], fun)

  defp sweep(current, %{options: options, write: write} = asked, before) do
    modules = Current.modules(current, asked.files, fn _ -> true end)
    show = shown(current, asked, before, &(&1.verdict in [:refuted, :aborted]))

    with {:ok, answers} <- Current.sweep(current, modules, watcher(options, show)),
         {:ok, unhandled} <- Current.unhandled(current, modules),
         {:ok, models} <- Current.models(current) do
      finish(options, answers, show)
      places = Enum.filter(unhandled, &(&1.kind != :lost or options[:lost_errors]))
      unread = Current.unread(current, asked.files)
      code = if options[:strict], do: code(answers, models, unread, asked), else: 0
      accepted = accepted_count(asked, answers)

      if json?(options),
        do:
          write.([
            Enum.map(places, &Report.json_unhandled/1),
            Enum.map(models, &Report.json_model/1),
            Enum.map(unread, &Report.json_unread/1),
            closing(
              current.project,
              asked,
              answers,
              %{question: :sweep, accepted: accepted},
              code
            )
          ]),
        else:
          write.([
            as_before(answers, asked, before),
            Report.unhandled(places -- Map.get(before, :unhandled, [])),
            Report.unread(unread -- Map.get(before, :unread, [])),
            Report.summary(answers),
            Report.models(models -- Map.get(before, :models, [])),
            Report.accepted(accepted),
            Report.engines(answers)
          ])

      others = %{unhandled: places, models: models, unread: unread}
      {:ok, code, answers |> by_claim() |> Map.merge(others)}
    end
  end

  defp check(current, asked, before) do
    modules = Current.modules(current, asked.files, & &1.written)

    if modules == [] do
      # With `--format json`, standard output has nothing but objects.
      say = if json?(asked.options), do: asked.warn, else: asked.write

      say.([
        "Nothing is written yet: no module says `use Sequent`.\n",
        "`mix sequent --sweep` shows what holds without that, and `mix sequent --against main` what an edit changed.\n"
      ])
    end

    check_modules(current, modules, asked, before)
  end

  defp check_modules(current, modules, %{options: options, write: write} = asked, before) do
    show =
      shown(current, asked, before, &(&1.verdict != :proved and accepted(asked, &1) == nil))

    with {:ok, answers} <- Current.check(current, modules, watcher(options, show)),
         {:ok, unchecked} <- Current.unchecked(current, modules),
         {:ok, models} <- Current.models(current) do
      finish(options, answers, show)
      stale = Settings.stale(asked.settings, answers, modules, &exists?(current, &1))
      unread = Current.unread(current, asked.files)
      accepted = accepted_count(asked, answers)
      code = with 0 <- code(answers, models, unread, asked), do: if(stale == [], do: 0, else: 2)

      if json?(options) do
        about = %{
          question: :check,
          accepted: accepted,
          not_needed: Enum.map(stale, &Report.not_needed/1)
        }

        write.([
          Enum.map(models, &Report.json_model/1),
          Enum.map(unread, &Report.json_unread/1),
          closing(current.project, asked, answers, about, code)
        ])
      else
        write.([
          as_before(answers, asked, before),
          Report.unread(unread -- Map.get(before, :unread, [])),
          if(answers != [], do: Report.summary(answers), else: []),
          Report.models(models -- Map.get(before, :models, [])),
          Report.accepted(accepted),
          Report.unchecked(unchecked),
          Report.stale(stale),
          Report.engines(answers)
        ])
      end

      {:ok, code, answers |> by_claim() |> Map.merge(%{models: models, unread: unread})}
    end
  end

  # -- Again after each change -------------------------------------------------------------------

  # Two laws can have the same name, if they take different arguments. So can one claim be there for several examples.
  defp by_claim(answers), do: Enum.group_by(answers, & &1.claim)

  defp news?(before, answer),
    do: not Enum.any?(Map.get(before, answer.claim, []), &Answer.same?(&1, answer))

  defp as_before(_, _, before) when before == %{}, do: []

  defp as_before(answers, asked, before),
    do: answers |> Enum.count(&(not shown?(asked, before, &1, nil))) |> Report.as_before()

  # This ends only when the project itself changes, or with Ctrl+C.
  defp watch(project, asked) do
    # What was saved while the project was compiled for the first time is seen now, and compiled below.
    seen = Watch.look(watched(project))
    {:ok, spare} = Standby.start_link(Current.paths(project))

    try do
      asked = put_in(asked.options[:spare], spare)
      watch(project, asked, seen, [], %{})
    after
      Standby.stop(spare)
    end
  end

  defp watch(project, asked, seen, changed, before) do
    started = System.monotonic_time(:millisecond)

    if changed != [],
      do: asked.write.(Report.changed(changed, NaiveDateTime.to_time(NaiveDateTime.local_now())))

    answers =
      with {:ok, project} <- Project.again(project),
           {:ok, settings} <- Settings.read(project.root),
           asked = %{asked | settings: settings, changed: changed},
           {:ok, _, answers} <- one_version(project, asked, before) do
        answers
      else
        :error ->
          before

        {:error, message} ->
          asked.warn.(["aborted    ", message |> Project.stop() |> elem(1), "\n"])
          before
      end

    asked.write.(Report.waiting(System.monotonic_time(:millisecond) - started))
    {changed, now} = Watch.wait(watched(project), seen)

    if Enum.any?(changed, &(&1 in project.settings)) do
      {:error, "#{Enum.join(changed, ", ")} changed. Start `mix sequent --watch` again."}
    else
      Watch.renew(changed, seen, now)
      watch(project, asked, now, changed, answers)
    end
  end

  defp watched(project), do: [Settings.file_name() | project.sources ++ project.settings]

  # -- One name ----------------------------------------------------------------------------------

  # The answers of the last run are used, so mostly this only looks them up.
  defp explain_claims(project, %{options: options} = asked) do
    name = options[:explain]

    open(project, asked, fn current ->
      with {:ok, module, about?} <- named(current, name),
           nil <- Enum.find(Current.unread(current, []), &(elem(&1, 0) == module)),
           {:ok, answers} <- answers(current, module) do
        answers |> Enum.filter(&about?.(elem(&1.claim, 1))) |> explain_each(current, asked)
      else
        {module, _, _} = unread when is_atom(module) ->
          if json?(options),
            do: asked.write.(Report.json_unread(unread)),
            else: asked.write.(Report.unread([unread]))

          0

        {:error, _} = error ->
          error
      end
    end)
  end

  defp explain_each([], _, asked) do
    {:error,
     "There is nothing to say about #{asked.options[:explain]}. Only laws, public functions with a `@spec` and functions with an `@ensures` are checked."}
  end

  defp explain_each(answers, current, asked) do
    write = if json?(asked.options), do: &Report.json/3, else: &Report.explain/3

    for answer <- answers,
        do: asked.write.(write.(current.program, answer, accepted(asked, answer)))

    asked.write.(
      if json?(asked.options),
        do: closing(current.project, asked, answers, %{question: :explain}, 0),
        else: Report.engines(answers)
    )

    0
  end

  defp answers(current, module) do
    if current.index.modules[module].written,
      do: Current.check(current, [module]),
      else: Current.sweep(current, [module])
  end

  # `Shop`, `Shop.total` or `Shop.total/1`. The name comes from outside, so it is compared as a text.
  defp named(current, text) do
    found =
      for module <- Map.keys(current.index.modules),
          rest = after_module(text, inspect(module)),
          do: {module, rest}

    # `Shop.Cart` is a module, and could be a function of `Shop` only if it began with a small letter.
    case Enum.min_by(found, &String.length(elem(&1, 1)), fn -> nil end) do
      nil ->
        {:error,
         "There is no module for #{text}. Write a name such as `Shop`, `Shop.total` or `Shop.total/1`."}

      {module, ""} ->
        {:ok, module, fn _ -> true end}

      {module, rest} ->
        {:ok, module, fn {_, name, arity} -> rest in ["#{name}", "#{name}/#{arity}"] end}
    end
  end

  defp after_module(text, text), do: ""

  defp after_module(text, module) do
    if String.starts_with?(text, module <> "."),
      do: String.replace_prefix(text, module <> ".", "")
  end

  defp exists?(current, module), do: is_map_key(current.index.modules, module)
  defp accepted(asked, answer), do: Settings.reason(asked.settings, answer)

  defp accepted_count(asked, answers), do: Enum.count(answers, &(accepted(asked, &1) != nil))

  # The answers that are accepted do not count. A wrong model does, also when nothing leans on it. A module that cannot be read is an
  # `unknown` of its own.
  defp code(answers, models, unread, asked) do
    allowed = Keyword.get_values(asked.options, :allow)

    cond do
      Enum.any?(models, &match?({_, {:differ, _}}, &1)) ->
        1

      code = needed(answers, asked, allowed) ->
        code

      unread != [] and "unknown" not in allowed ->
        2

      true ->
        0
    end
  end

  defp needed(answers, asked, allowed) do
    code = answers |> Enum.filter(&(accepted(asked, &1) == nil)) |> strict_code(allowed)
    if code != 0, do: code
  end

  defp json?(options), do: options[:format] == "json"

  # The last object. It says with what the answers were found, so that somebody else can do the same.
  defp closing(project, %{options: options}, answers, about, code) do
    about
    |> Map.merge(%{
      exit_code: code,
      environment: project.env,
      runs: options[:runs] || Trial.default_runs(),
      allowed: Keyword.get_values(options, :allow)
    })
    |> Report.json_run(answers)
  end

  # Writes one answer, when it is one that is shown.
  defp shown(current, %{options: options, write: write} = asked, before, shown?) do
    if json?(options),
      do: &write.(Report.json(current.program, &1, accepted(asked, &1))),
      else: fn answer ->
        if shown?(asked, before, answer, shown?),
          do: write.(Report.claim(current.program, answer, accepted(asked, answer)))
      end
  end

  defp shown?(asked, before, answer, shown?) when before == %{},
    do: asked.options[:all] == true or shown?.(answer)

  # While somebody works on a file, what is wrong there is said each time. Elsewhere only news is of interest, and here it is
  # news as well that something is proved.
  defp shown?(asked, before, answer, _) do
    (answer.verdict in [:refuted, :aborted] and answer.file in asked.changed) or
      news?(before, answer)
  end

  # In a terminal, results show as they arrive. Elsewhere they keep the order of the source.
  defp live?(options), do: IO.ANSI.enabled?() and not json?(options)

  defp watcher(options, show),
    do: if(live?(options), do: %{kept: &Enum.each(&1, show), new: show})

  defp finish(options, answers, show), do: if(not live?(options), do: Enum.each(answers, show))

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

  defp names(binaries),
    do:
      for(
        binary <- binaries,
        {:ok, module} <- [Reader.beam(binary)],
        uniq: true,
        do: module.module
      )
end
