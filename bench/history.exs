# The history set: refactoring commits of five public libraries. The held-out set has five others.
#
#     mix run bench/history.exs fetch      clone the libraries and compile all versions (needs the network)
#     mix run bench/history.exs            compare every edited function and print the numbers
#     mix run bench/history.exs --held-out the same for the held-out set (`fetch --held-out` before)
#     mix run bench/history.exs --only plug --limit 30 --json out.jsonl
#
# Everything is written below _build/bench. How commits are chosen is described in docs/specs/SQ.12.

Code.require_file("score.exs", __DIR__)

defmodule Sequent.Bench.History do
  alias Sequent.Against
  alias Sequent.Against.Changes
  alias Sequent.Bench.Score
  alias Sequent.Peer
  alias Sequent.Program
  alias Sequent.Reader
  alias Sequent.Report
  alias Sequent.Revision

  # Name, address, tag, the commit that this tag has to be, and a digest of the commits that the rule chooses.
  @libraries [
    {"plug", "https://github.com/elixir-plug/plug.git", "v1.21.0",
     "41d2f0f9b4e73d63f1186f5eebac1cd81d8e91a9", "86186729924bee33"},
    {"decimal", "https://github.com/ericmj/decimal.git", "v3.2.1",
     "86e05e26827e3c7b6f5d4a1c795df08c7f527cbd", "f5adbf593cfb0fee"},
    {"jason", "https://github.com/michalmuskala/jason.git", "v1.4.4",
     "926d2ac6cc0271b9a7079b2ec16ae0cf802f7963", "5a926805392bc2fa"},
    {"mint", "https://github.com/elixir-mint/mint.git", "v1.12.1",
     "5a65111680ea3098e7e93c34d436d19486490792", "38f555c7edc7bef1"},
    {"nimble_options", "https://github.com/dashbitco/nimble_options.git", "v1.2.0",
     "7e3f8737e80cc7c76c36c3e9932c63dbce2e8229", "03cdfd9805e255ec"}
  ]
  # Nobody looks at these commits or at single answers about them. Only the numbers count.
  @held_out [
    {"ecto", "https://github.com/elixir-ecto/ecto.git", "v3.15.0",
     "3476e19df6bef78c47f9919a3d26ccae65513767", "c0452cdaa559c869"},
    {"gettext", "https://github.com/elixir-gettext/gettext.git", "v1.1.0",
     "1b0d9e91fe55837b1eb31f1a364bf42ab323876b", "c370c69a39f2ab74"},
    {"nimble_parsec", "https://github.com/dashbitco/nimble_parsec.git", "v1.4.2",
     "e20b0b366463695bff1040120700efdd8d31ae05", "6afb54935c41b51b"},
    {"makeup", "https://github.com/elixir-makeup/makeup.git", "v1.2.3",
     "d0631abbf4fffa57781e332a58a9d013b9aabf06", "0d4e5d7a0d424fac"},
    {"earmark_parser", "https://github.com/RobertDober/earmark_parser.git", "v1.4.49",
     "aa05740667a9f845ac1126b3d4c04d0ed042dca6", "be0075dc3ef89b43"}
  ]
  @subject ~r/refactor|simplify|clean up|cleanup|perf|optimi|rewrite/i
  @commits 20
  # So many edited functions are an ordinary commit, and so many calls that return a value are a test.
  @ordinary 12
  @tested 30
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

    set = if options[:held_out], do: "history, held out", else: "history"
    count = length(libraries(chosen(options)))
    IO.puts(Score.heading(set, "#{count} libraries at the commits in bench/history.exs", options))
    started = System.monotonic_time(:millisecond)

    answers =
      for library <- libraries(chosen(options)),
          pair <- pairs(library),
          answer <- compare(library, pair, options),
          do: answer

    if options[:json],
      do:
        File.write!(
          options[:json],
          Enum.map(answers, &[JSON.encode_to_iodata!(Map.drop(&1, [:answer])), "\n"])
        )

    print(answers, options, System.monotonic_time(:millisecond) - started)

    # The floor is for the whole set, with the usual limits.
    if Keyword.drop(options, [:json, :jobs, :slow]) == [],
      do: Score.finish(set, Enum.count(answers, &(&1.is == :same)))
  end

  defp chosen(options),
    do: if(options[:held_out], do: ["--held-out"], else: List.wrap(options[:only]))

  defp libraries([]), do: @libraries
  defp libraries(["--held-out"]), do: @held_out
  defp libraries(names), do: Enum.filter(@libraries ++ @held_out, &(elem(&1, 0) in names))

  # -- Fetching ----------------------------------------------------------------------------------

  defp fetch({name, url, tag, commit, chosen}) do
    folder = Path.join(@root, name)

    # A clone that was stopped halfway must not be taken for a whole one, so it gets its name at the end.
    unless File.dir?(folder) do
      beside = folder <> ".part"
      File.rm_rf!(beside)
      run!("git", ["clone", "--quiet", "--branch", tag, url, beside], ".")
      # A tag can be moved, and a commit cannot.
      found = String.trim(run!("git", ["rev-parse", "HEAD"], beside))
      if found != commit, do: raise("#{name}: #{tag} is #{found}, and should be #{commit}")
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
    selection!(name, Enum.reverse(kept), chosen)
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

  defp pairs({name, _, _, _, chosen}) do
    case File.read(Path.join(@root, "#{name}.pairs")) do
      {:ok, binary} ->
        binary |> :erlang.binary_to_term() |> elem(0) |> then(&selection!(name, &1, chosen))

      {:error, _} ->
        raise "run `mix run bench/history.exs fetch` first"
    end
  end

  # The numbers of two runs can only be compared if both looked at the same commits.
  defp selection!(name, pairs, chosen) do
    commits = Enum.map_join(pairs, "\n", &elem(&1, 0))
    digest = :crypto.hash(:sha256, commits) |> Base.encode16(case: :lower) |> binary_part(0, 16)

    if digest != chosen,
      do:
        raise(
          "#{name}: the rule chose other commits than before (#{digest} in place of #{chosen})"
        )

    pairs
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

  defp compare(library, {commit, parent, subject}, options) do
    name = elem(library, 0)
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

    by_commit(answers)
    times = answers |> Enum.map(& &1.ms) |> Score.times()

    IO.puts(
      "\nms for each function: median #{times.median}, ninth decile #{times.ninth}, slowest #{times.slowest}. " <>
        "All together #{milliseconds}"
    )

    tested(answers)

    for one <- answers |> Enum.sort_by(&(-&1.ms)) |> Enum.take(options[:slow] || 0),
        do:
          IO.puts(
            "  #{String.pad_leading("#{one.ms}", 6)}  #{one.is}  #{one.library} #{one.commit} #{one.function}"
          )
  end

  # One large commit has as many functions as sixty small ones. So this counts what somebody meets who edits a few functions.
  defp by_commit(answers) do
    commits = for {_, answers} <- Enum.group_by(answers, &{&1.library, &1.commit}), do: answers
    ordinary = for answers <- commits, length(answers) <= @ordinary, answer <- answers, do: answer
    row("small commits", ordinary)

    shares =
      for answers <- commits,
          do: round(100 * Enum.count(answers, &(&1.is == :same)) / length(answers))

    IO.puts(
      "#{length(commits)} commits. In the median one #{Score.times(shares).median}% are the same"
    )
  end

  # `same` is a proof, and does not need a run. For everything else, runs that returned nothing are no evidence.
  defp tested(answers) do
    returned = for %{runs: %{returned: returned}} <- answers, do: returned
    hardly = Enum.count(returned, &(&1 in 1..(@tested - 1)))
    never = Enum.count(returned, &(&1 == 0)) + Enum.count(answers, &(&1.runs == nil))

    IO.puts(
      "Runs: #{length(answers) - hardly - never} functions returned at least #{@tested} times, #{hardly} less often, #{never} never"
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
