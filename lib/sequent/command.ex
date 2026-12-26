defmodule Sequent.Command do
  @moduledoc """
  What `mix sequent` does, apart from being a Mix task.

  `run/2` returns the exit code and leaves the VM running, so it can be used from other tools.
  """

  alias Sequent.Against
  alias Sequent.Against.Changes
  alias Sequent.Current
  alias Sequent.Index
  alias Sequent.Kept
  alias Sequent.Program
  alias Sequent.Project
  alias Sequent.Reader
  alias Sequent.Report
  alias Sequent.Revision
  alias Sequent.Store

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
         :ok <- Project.ready(),
         {:ok, project} <- Project.current() do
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

    Current.with_store(project, options, fn store ->
      question = {:against, options[:runs], changes.edited}
      versions = for side <- [new, old], do: Enum.map(side, &Store.key/1)

      Kept.all(store, {question, versions, Index.base(project.libraries)}, fn ->
        Project.with_peer(project.libraries, peer_options, fn peer ->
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
    Current.open(project, options, fn current ->
      modules = Current.modules(current, files, fn _ -> true end)
      show = shown(current, write, &(options[:all] == true or &1.verdict in [:refuted, :aborted]))

      with {:ok, answers} <- Current.sweep(current, modules, watcher(options, show)) do
        finish(options, answers, show)
        if not json?(options), do: write.(Report.summary(answers))
        if options[:strict], do: strict_code(answers, []), else: 0
      end
    end)
  end

  defp check(project, options, files, write) do
    Current.open(project, options, fn current ->
      case Current.modules(current, files, & &1.written) do
        [] ->
          write.([
            "Nothing is written yet: no module says `use Sequent`.\n",
            "`mix sequent --sweep` shows what holds without that, and `mix sequent --against main` what an edit changed.\n"
          ])

          0

        modules ->
          check_modules(current, modules, write)
      end
    end)
  end

  defp check_modules(%{options: options} = current, modules, write) do
    show = shown(current, write, &(options[:all] == true or &1.verdict != :proved))

    with {:ok, answers} <- Current.check(current, modules, watcher(options, show)),
         {:ok, unchecked} <- Current.unchecked(current, modules) do
      finish(options, answers, show)
      if not json?(options), do: write.([Report.summary(answers), Report.unchecked(unchecked)])
      strict_code(answers, Keyword.get_values(options, :allow))
    end
  end

  defp json?(options), do: options[:format] == "json"

  # Writes one answer, when it is one that is shown.
  defp shown(current, write, shown?) do
    if json?(current.options),
      do: &write.(Report.json(current.program, &1)),
      else: fn answer ->
        if shown?.(answer), do: write.(Report.claim(current.program, answer))
      end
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
