# How long does it take from saving a file to the last answer?
#
#     mix run bench/history.exs fetch           clone the libraries (needs the network)
#     mix run bench/watch.exs                   replay the last 50 changes of each library
#     mix run bench/watch.exs --only jason --edits 20 --json out.jsonl
#
# A copy of each library lists Sequent as a package and runs `mix sequent --watch --sweep`. Then the changes of its history are
# written into lib/ one after the other, and the time is taken until the command says that it is done. That is what
# somebody who saves a file waits for: noticing the change, compiling, running and proving.

defmodule Sequent.Bench.Watch do
  @libraries ["plug", "decimal", "jason", "mint", "nimble_options"]
  @root "_build/bench"
  @patience 120_000

  def main(arguments) do
    {options, []} =
      OptionParser.parse!(arguments, strict: [only: :string, edits: :integer, json: :string])

    file = if options[:json], do: File.open!(options[:json], [:write])

    # Each round is written at once, so a run that is stopped was not for nothing.
    keep = fn round ->
      if file, do: IO.binwrite(file, [JSON.encode_to_iodata!(round), "\n"])
      round
    end

    rounds =
      for name <- if(options[:only], do: [options[:only]], else: @libraries),
          round <- replay(name, options[:edits] || 50, keep),
          do: round

    for {name, rounds} <- Enum.group_by(rounds, & &1.library), do: say(name, rounds)
    say("all", rounds)
  end

  defp replay(name, count, keep) do
    folder = copy(name)

    log = [
      "log",
      "--first-parent",
      "--format=%H",
      "--max-count=#{count + 1}",
      "HEAD",
      "--",
      "lib"
    ]

    [first | commits] = folder |> git(log) |> String.split() |> Enum.reverse()
    write(folder, first)
    # Answers from the last time would make this look faster than it is.
    File.rm(Path.join(folder, "_build/sequent/answers"))

    command = System.find_executable("mix")
    arguments = ["sequent", "--watch", "--sweep"]

    port =
      Port.open({:spawn_executable, command}, [
        :binary,
        :stderr_to_stdout,
        line: 10_000,
        args: arguments,
        cd: folder,
        env: [{~c"MIX_ENV", ~c"dev"}]
      ])

    {:os_pid, pid} = Port.info(port, :os_pid)

    try do
      done(port, [])

      for commit <- commits, changed?(folder, commit) do
        write(folder, commit)
        saved = now()
        {inside, lines} = done(port, [])

        keep.(%{
          library: name,
          commit: commit,
          total: now() - saved,
          inside: inside,
          compiled: not Enum.any?(lines, &(&1 =~ "Compilation error")),
          news: Enum.count(lines, &(&1 =~ ~r/^(proved|refuted|unknown|proved_if\w*) /))
        })
      end
    after
      System.cmd("/bin/sh", ["-c", "kill $1", "sh", "#{pid}"])
    end
  end

  # What the command says until it waits again.
  defp done(port, lines) do
    receive do
      {^port, {:data, {_, "Done in " <> rest}}} ->
        {time, _} = Integer.parse(rest)
        {time, lines}

      {^port, {:data, {_, line}}} ->
        done(port, [line | lines])
    after
      @patience ->
        raise "no answer. The last lines were:\n#{lines |> Enum.take(20) |> Enum.reverse() |> Enum.join("\n")}"
    end
  end

  # Mix takes Sequent off the code path unless the project lists it.
  defp copy(name) do
    folder = Path.expand(Path.join([@root, "watch", name]))

    unless File.dir?(folder) do
      File.mkdir_p!(Path.dirname(folder))
      git(".", ["clone", "--quiet", Path.expand(Path.join(@root, name)), folder])
      File.cp_r!(Path.join([@root, name, "deps"]), Path.join(folder, "deps"))
      mix = Path.join(folder, "mix.exs")
      text = File.read!(mix)
      package = ~s({:sequent, path: "#{File.cwd!()}", runtime: false})
      true = text =~ "deps: deps()"
      File.write!(mix, String.replace(text, "deps: deps()", "deps: [#{package} | deps()]"))
    end

    folder
  end

  defp changed?(folder, commit),
    do: git(folder, ["diff", "--name-only", commit, "--", "lib"]) != ""

  # Files that the commit does not have are deleted.
  defp write(folder, commit),
    do: git(folder, ["restore", "--source", commit, "--worktree", "lib"])

  defp git(folder, arguments) do
    {output, 0} = System.cmd("git", arguments, cd: folder, stderr_to_stdout: true)
    String.trim(output)
  end

  defp now, do: System.monotonic_time(:millisecond)

  defp say(name, rounds) do
    {compiled, broken} = Enum.split_with(rounds, & &1.compiled)
    times = compiled |> Enum.map(& &1.total) |> Enum.sort()
    inside = compiled |> Enum.map(& &1.inside) |> Enum.sort()
    at = fn list, part -> Enum.at(list, trunc(length(list) * part), 0) end

    IO.puts(
      "#{String.pad_trailing(name, 15)} #{length(compiled)} changes: half within #{at.(times, 0.5)} ms " <>
        "(#{at.(inside, 0.5)} ms after noticing), nine tenths within #{at.(times, 0.9)} ms, slowest #{List.last(times)} ms" <>
        if(broken == [], do: "", else: "; #{length(broken)} more do not compile")
    )
  end
end

Sequent.Bench.Watch.main(System.argv())
