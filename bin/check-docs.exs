# Checks the documents of this repository. Run it with: elixir bin/check-docs.exs
#
#   * every relative link leads to a file, and every anchor to a heading;
#   * requirements and tests are defined once, in order, in the spec that owns them;
#   * every requirement or test that is mentioned anywhere exists;
#   * every requirement is covered by at least one test in its spec;
#   * every row of a test table names a file that exists, or a milestone. A spec with the status "implemented" has no such milestone.
#
# If the file named in FORBIDDEN_NAMES exists, none of the words in it may occur. The list is kept outside
# of the repository, because it would itself break the rule.

defmodule CheckDocs do
  def run(root) do
    files =
      for pattern <- [
            "*.md",
            "docs/**/*.md",
            "guides/*.md",
            "notebooks/*.livemd",
            ".agents/**/*.md"
          ],
          file <- Path.wildcard(Path.join(root, pattern), match_dot: true),
          do: {Path.relative_to(file, root), File.read!(file)}

    specs = Enum.filter(files, fn {file, _} -> file =~ ~r"docs/specs/SQ\.\d\d" end)
    defined = Enum.flat_map(specs, fn {file, text} -> defined(file, text) end)
    ids = MapSet.new(defined, &elem(&1, 0))

    problems =
      Enum.flat_map(files, fn {file, text} ->
        links(root, file, text) ++ unknown(file, text, ids)
      end) ++
        order(defined) ++
        Enum.flat_map(specs, &uncovered/1) ++
        Enum.flat_map(specs, &places(root, &1)) ++ forbidden(root)

    Enum.each(problems, &IO.puts(:stderr, &1))
    requirements = Enum.count(ids, &(&1 =~ "-R"))
    tests = MapSet.size(ids) - requirements

    IO.puts(
      "#{length(files)} documents, #{requirements} requirements, #{tests} tests, #{length(problems)} problems"
    )

    if problems != [], do: System.halt(1)
  end

  defp defined(file, text) do
    [_, number] = Regex.run(~r"SQ\.(\d\d)", file)

    # A requirement starts a list item, a test starts a table row. Anything else only mentions one.
    for [_, id] <-
          Regex.scan(~r/^(?:- \*\*(?=SQ\d\d-R)|\| (?=SQ\d\d-T))(SQ\d\d-[RT]\d+)(?:\*\*| )/m, text) do
      {id, file, String.starts_with?(id, "SQ#{number}-")}
    end
  end

  defp order(defined) do
    wrong = for {id, file, false} <- defined, do: "#{file}: #{id} is defined in the wrong spec"

    steps =
      for {{file, kind}, entries} <-
            Enum.group_by(defined, fn {id, file, _} -> {file, String.at(id, 5)} end) do
        numbers =
          for {id, _, _} <- entries, do: id |> String.slice(6..-1//1) |> String.to_integer()

        if numbers == Enum.to_list(1..length(numbers)),
          do: [],
          else: ["#{file}: #{kind} numbers are not 1, 2, 3 ..."]
      end

    wrong ++ Enum.concat(steps)
  end

  defp unknown(file, text, ids) do
    for [id] <- Regex.scan(~r/SQ\d\d-[RT]\d+/, text),
        id not in ids,
        uniq: true,
        do: "#{file}: #{id} does not exist"
  end

  defp uncovered({file, text}) do
    rows = Regex.scan(~r/^\| SQ\d\d-T\d+ \|.*\|([^|]*)\|\s*$/m, text)

    covered =
      for [_, cell] <- rows,
          [number] <- Regex.scan(~r/R\d+/, cell),
          into: MapSet.new(),
          do: number

    for [_, number] <- Regex.scan(~r/^- \*\*SQ\d\d-(R\d+)\*\*/m, text), number not in covered do
      "#{file}: no test covers #{number}"
    end
  end

  # A file without a folder is one of the tests, and one without its folder below `.github` is a workflow.
  @folders ["", "test/sequent", ".github/workflows"]

  defp places(root, {file, text}) do
    implemented? = text =~ ~r/^  status: implemented$/m

    for [_, id, where] <- Regex.scan(~r/^\| (SQ\d\d-T\d+) \|.*\|([^|]*)\|[^|]*\|\s*$/m, text),
        problem <- place(root, where, implemented?),
        do: "#{file}: #{id} #{problem}"
  end

  defp place(root, where, implemented?) do
    names = for [_, name] <- Regex.scan(~r/`([^`]+)`/, where), do: name

    missing =
      Enum.reject(names, fn name ->
        Enum.any?(@folders, &File.regular?(Path.join([root, &1, name])))
      end)

    cond do
      missing != [] -> ["names #{Enum.join(missing, ", ")}, and there is no such file"]
      names != [] -> []
      where =~ ~r/^ not built, M\d $/ and not implemented? -> []
      true -> ["names no file"]
    end
  end

  defp links(root, file, text) do
    text = Regex.replace(~r/```.*?```/s, text, "")

    for [_, target] <- Regex.scan(~r/\]\(([^)\s]+)\)/, text),
        not (target =~ ~r"^(https?:|mailto:)"),
        problem = broken(root, file, text, target),
        do: "#{file}: #{problem}"
  end

  defp broken(root, file, text, target) do
    {path, anchor} =
      case String.split(target, "#", parts: 2) do
        [path, anchor] -> {path, anchor}
        [path] -> {path, nil}
      end

    full = root |> Path.join(Path.dirname(file)) |> Path.join(path) |> Path.expand()

    cond do
      path != "" and not File.exists?(full) ->
        "#{target} leads nowhere"

      anchor && not anchor?(if(path == "", do: text, else: File.read!(full)), anchor) ->
        "#{target}: no such heading"

      true ->
        nil
    end
  end

  defp anchor?(text, anchor) do
    Regex.scan(~r/^#+ (.+)$/m, text)
    |> Enum.any?(fn [_, heading] ->
      heading
      |> String.downcase()
      |> String.replace(~r/[^\w\- ]/u, "")
      |> String.replace(" ", "-") == anchor
    end)
  end

  defp forbidden(root) do
    with path when path != nil <- System.get_env("FORBIDDEN_NAMES"),
         {:ok, names} <- File.read(path) do
      {files, 0} = System.cmd("git", ["ls-files", "-co", "--exclude-standard"], cd: root)
      names = names |> String.split("\n", trim: true) |> MapSet.new(&String.downcase/1)

      for file <- String.split(files, "\n", trim: true),
          not String.starts_with?(file, ["LICENSE", "priv/cpc/"]),
          {:ok, text} <- [File.read(Path.join(root, file))],
          word <-
            text |> String.downcase() |> String.split(~r/[^\w.-]+/u, trim: true) |> Enum.uniq(),
          word in names,
          do: "#{file}: the word #{word} is on the list of names"
    else
      _ -> []
    end
  end
end

CheckDocs.run(Path.expand("..", __DIR__))
