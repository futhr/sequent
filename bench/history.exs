# The history set: refactoring commits of five public libraries. The held-out set has five others.
#
#     mix run bench/history.exs fetch      clone the libraries and compile all versions (needs the network)
#     mix run bench/history.exs            compare every edited function and print the numbers
#     mix run bench/history.exs --held-out the same for the held-out set (`fetch --held-out` before)
#     mix run bench/history.exs --only plug --limit 30 --json out.jsonl
#
# Everything is written below _build/bench. How commits are chosen is described in docs/specs/SQ.12.

defmodule Sequent.Bench.History do
  alias Sequent.Against
  alias Sequent.Against.Changes
  alias Sequent.Peer
  alias Sequent.Program
  alias Sequent.Reader
  alias Sequent.Report
  alias Sequent.Revision

  @libraries [
    {"plug", "https://github.com/elixir-plug/plug.git", "v1.21.0"},
    {"decimal", "https://github.com/ericmj/decimal.git", "v3.2.1"},
    {"jason", "https://github.com/michalmuskala/jason.git", "v1.4.4"},
    {"mint", "https://github.com/elixir-mint/mint.git", "v1.12.1"},
    {"nimble_options", "https://github.com/dashbitco/nimble_options.git", "v1.2.0"}
  ]
  # Nobody looks at these commits or at single answers about them. Only the numbers count.
  @held_out [
    {"ecto", "https://github.com/elixir-ecto/ecto.git", "v3.15.0"},
    {"gettext", "https://github.com/elixir-gettext/gettext.git", "v1.1.0"},
    {"nimble_parsec", "https://github.com/dashbitco/nimble_parsec.git", "v1.4.2"},
    {"makeup", "https://github.com/elixir-makeup/makeup.git", "v1.2.3"},
    {"earmark_parser", "https://github.com/RobertDober/earmark_parser.git", "v1.4.49"}
  ]
  @subject ~r/refactor|simplify|clean up|cleanup|perf|optimi|rewrite/i
  @commits 20
  @root "_build/bench"

  def main(["fetch" | rest]) do
    File.mkdir_p!(@root)

    libraries(rest)
    |> Task.async_stream(&fetch/1, timeout: :infinity, max_concurrency: 5)
    |> Stream.run()
  end

  def main(arguments) do
    {options, []} =
      OptionParser.parse!(arguments,
        strict: [
          only: :string,
          held_out: :boolean,
          limit: :integer,
          json: :string,
          runs: :integer,
          jobs: :integer,
          slow: :integer
        ]
      )

    started = System.monotonic_time(:millisecond)

    answers =
      for {name, _, _} = library <- libraries(chosen(options)),
          pair <- pairs(name),
          answer <- compare(library, pair, options),
          do: answer

    if options[:json],
      do:
        File.write!(
          options[:json],
          Enum.map(answers, &[JSON.encode_to_iodata!(Map.drop(&1, [:answer])), "\n"])
        )

    print(answers, options, System.monotonic_time(:millisecond) - started)
  end

  defp chosen(options),
    do: if(options[:held_out], do: ["--held-out"], else: List.wrap(options[:only]))

  defp libraries([]), do: @libraries
  defp libraries(["--held-out"]), do: @held_out
  defp libraries(names), do: Enum.filter(@libraries ++ @held_out, &(elem(&1, 0) in names))

  # -- Fetching ----------------------------------------------------------------------------------

  defp fetch({name, url, tag}) do
    folder = Path.join(@root, name)

    # A clone that was stopped halfway must not be taken for a whole one, so it gets its name at the end.
    unless File.dir?(folder) do
      beside = folder <> ".part"
      File.rm_rf!(beside)
      run!("git", ["clone", "--quiet", "--branch", tag, url, beside], ".")
      run!("mix", ["deps.get"], beside)
      File.rename!(beside, folder)
    end

    run!("mix", ["compile"], folder)

    {kept, dropped} = choose(name, candidates(folder), [], 0)

    File.write!(
      Path.join(@root, "#{name}.pairs"),
      :erlang.term_to_binary({Enum.reverse(kept), dropped})
    )

    IO.puts("#{name}: #{length(kept)} commits kept, #{dropped} do not compile")
  end

  # Newest first, without merges, because a merge repeats what its commits did.
  defp candidates(folder) do
    for line <- lines(run!("git", ["log", "--no-merges", "--format=%H %P %s"], folder)),
        [commit, parent, subject] <- [String.split(line, " ", parts: 3)],
        subject =~ @subject,
        files = lines(run!("git", ["diff", "--name-only", parent, commit], folder)),
        Enum.any?(files, &String.starts_with?(&1, "lib/")),
        "mix.lock" not in files,
        do: {commit, parent, subject}
  end

  defp choose(_, [], kept, dropped), do: {kept, dropped}
  defp choose(_, _, kept, dropped) when length(kept) == @commits, do: {kept, dropped}

  # A few at a time, until enough of them compile.
  defp choose(name, candidates, kept, dropped) do
    {some, rest} = Enum.split(candidates, 4)

    built =
      some
      |> Task.async_stream(
        fn {commit, parent, _} = pair -> {pair, beams(name, commit), beams(name, parent)} end,
        timeout: :infinity,
        max_concurrency: 4
      )
      |> Enum.map(fn {:ok, {pair, new, old}} ->
        {pair, match?({:ok, [_ | _]}, new) and match?({:ok, [_ | _]}, old)}
      end)

    {good, bad} = Enum.split_with(built, &elem(&1, 1))
    room = @commits - length(kept)
    good = good |> Enum.map(&elem(&1, 0)) |> Enum.take(room)
    choose(name, rest, Enum.reverse(good) ++ kept, dropped + length(bad))
  end

  defp beams(name, commit) do
    root = Path.expand(Path.join(@root, name))
    build = Path.join(root, "_build/dev")

    packages =
      for path <- Path.wildcard(Path.join(build, "lib/*")),
          package = Path.basename(path),
          package != name,
          do: String.to_atom(package)

    project = %{
      root: root,
      lockfile: Path.join(root, "mix.lock"),
      build: build,
      deps: Path.join(root, "deps"),
      packages: packages,
      local: %{},
      env: :dev
    }

    Revision.beams(project, commit, current_packages: true, keep: 1_000, limit: 60_000)
  end

  defp pairs(name) do
    case File.read(Path.join(@root, "#{name}.pairs")) do
      {:ok, binary} -> binary |> :erlang.binary_to_term() |> elem(0)
      {:error, _} -> raise "run `mix run bench/history.exs fetch` first"
    end
  end

  defp run!(program, arguments, folder) do
    case System.cmd(program, arguments,
           cd: folder,
           stderr_to_stdout: true,
           env: [{"MIX_ENV", "dev"}]
         ) do
      {output, 0} ->
        output

      {output, _} ->
        raise "#{program} #{Enum.join(arguments, " ")} failed in #{folder}:\n#{output}"
    end
  end

  defp lines(output), do: String.split(output, "\n", trim: true)

  # -- Comparing ---------------------------------------------------------------------------------

  defp compare({name, _, _}, {commit, parent, subject}, options) do
    {:ok, new} = beams(name, commit)
    {:ok, old} = beams(name, parent)

    own =
      for binary <- new ++ old,
          {:ok, module} <- [Reader.beam(binary)],
          uniq: true,
          do: module.module

    program = Program.new(new: new, old: old, own: own)
    changes = Changes.list(program)

    edited =
      if options[:limit], do: Enum.take(changes.edited, options[:limit]), else: changes.edited

    libraries =
      Path.wildcard(Path.join([@root, name, "_build/dev/lib/*/ebin"]))
      |> Enum.reject(&(&1 =~ "/#{name}/ebin"))
      |> Enum.map(&Path.expand/1)

    {:ok, peer} =
      Peer.start(libraries, new: new, old: old, changed: Changes.modules(program))

    try do
      {microseconds, {:ok, answers}} =
        :timer.tc(fn ->
          Against.run(
            program,
            edited,
            [peer: peer] ++ Keyword.take(options, [:runs, :jobs, :steps])
          )
        end)

      slowest = Enum.max_by(answers, & &1.time, fn -> nil end)

      IO.puts(
        :stderr,
        "#{name} #{String.slice(commit, 0, 10)}: #{length(answers)} functions in #{div(microseconds, 1000)} ms" <>
          if(slowest,
            do:
              ", slowest #{slowest.time} ms #{Sequent.Message.function(elem(slowest.claim, 1))}",
            else: ""
          )
      )

      for answer <- answers do
        %{
          library: name,
          commit: String.slice(commit, 0, 10),
          subject: subject,
          function: Sequent.Message.function(elem(answer.claim, 1)),
          answer: answer,
          is: Report.name(answer),
          kind: answer.kind,
          ms: answer.time,
          commit_ms: div(microseconds, 1000),
          runs: answer.runs,
          up_to: answer.up_to,
          if: Enum.map(answer.assumptions, &inspect/1),
          example: example(answer)
        }
      end
    after
      Peer.stop(peer)
    end
  end

  # -- Numbers -----------------------------------------------------------------------------------

  defp print(answers, options, milliseconds) do
    IO.puts("library          functions  same same_if different open aborted")
    for {name, answers} <- Enum.group_by(answers, & &1.library), do: row(name, answers)
    row("all", answers)

    times = answers |> Enum.map(& &1.ms) |> Enum.sort()
    at = fn part -> Enum.at(times, min(trunc(length(times) * part), length(times) - 1)) end

    IO.puts(
      "\nms for each function: median #{at.(0.5)}, ninth decile #{at.(0.9)}, slowest #{List.last(times)}. All together #{milliseconds}"
    )

    for one <- answers |> Enum.sort_by(&(-&1.ms)) |> Enum.take(options[:slow] || 0),
        do:
          IO.puts(
            "  #{String.pad_leading("#{one.ms}", 6)}  #{one.is}  #{one.library} #{one.commit} #{one.function}"
          )
  end

  defp example(%{example: nil}), do: nil

  defp example(%{example: example, claim: {_, function}}) do
    %{
      call: Sequent.Message.call(function, example.arguments),
      before: Sequent.Message.outcome(example.before),
      now: Sequent.Message.outcome(example.outcome)
    }
  end

  defp row(name, answers) do
    counts = Enum.frequencies_by(answers, & &1.is)
    total = length(answers)
    same = counts[:same] || 0

    cells =
      for {word, width} <- [same: 6, same_if: 7, different: 9, open: 5, aborted: 7],
          do: String.pad_leading("#{counts[word] || 0}", width)

    IO.puts([
      String.pad_trailing(name, 17),
      String.pad_leading("#{total}", 9),
      cells,
      "   #{Float.round(100 * same / max(total, 1), 1)}% same"
    ])
  end
end

Sequent.Bench.History.main(System.argv())
