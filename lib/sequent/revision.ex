defmodule Sequent.Revision do
  @moduledoc """
  Gets the compiled code of an earlier version of the project from Git.

  The files of that version are written to a folder of their own below `_build/sequent/against`, and compiled there.
  The working tree, the index and the records of Git stay as they are. Packages are not compiled again: the earlier
  version uses the ones that the project uses now. Nothing is downloaded.

  Compiling an earlier version runs its macros and its configuration, exactly as `mix compile` would on that commit.
  Before that, the names in its sources become atoms in a fixed order. So the same commit always gives the same code, also
  where a macro goes through a map.

  Only the compiled modules are kept, for the five versions that were used last.
  """

  alias Sequent.Engine.Command

  @typedoc "The folder of the project, and what its build looks like."
  @type project :: %{
          required(:root) => Path.t(),
          required(:lockfile) => Path.t(),
          required(:build) => Path.t(),
          required(:deps) => Path.t(),
          required(:packages) => [atom()],
          required(:local) => %{atom() => Path.t()},
          required(:env) => atom(),
          optional(atom()) => term()
        }

  @typedoc "Why there is no earlier version to compare with."
  @type problem ::
          {:git, String.t()}
          | {:deps_changed, [String.t()]}
          | {:local_changed, [atom()]}
          | {:compile, String.t()}

  # Half an hour. This only stops a compiler that hangs.
  @limit 1_800_000
  # This many earlier versions are kept.
  @kept 5
  # A work folder that is older than this many seconds was left behind by a run that was stopped.
  @abandoned 3600

  @doc """
  The commit to compare with.

  That is the last commit that `HEAD` and the named revision have in common, so later work of others on that branch is
  not reported. With `exact?` it is the named revision itself.
  """
  @spec commit(Path.t(), String.t(), boolean()) :: {:ok, String.t()} | {:error, problem()}
  def commit(root, revision, exact?) do
    case git(root, [
           "rev-parse",
           "--verify",
           "--quiet",
           "--end-of-options",
           revision <> "^{commit}"
         ]) do
      {:ok, named} ->
        if exact?, do: {:ok, named}, else: merge_base(root, named, revision)

      {:error, {:git, ""}} ->
        {:error, {:git, "Git does not know the revision #{inspect(revision)}"}}

      error ->
        error
    end
  end

  defp merge_base(root, named, revision) do
    with {:error, _} <- git(root, ["merge-base", "HEAD", named]) do
      {:error,
       {:git, "HEAD and #{revision} have no commit in common. A shallow clone can be the reason"}}
    end
  end

  @doc """
  The contents of the `.beam` files of the project at a commit.

  Options: `:current_packages`, compare also when `mix.lock` changed; `:keep`, how many versions are kept; and `:limit`, how
  long compiling may take, in milliseconds.
  """
  @spec beams(project(), String.t(), keyword()) :: {:ok, [binary()]} | {:error, problem()}
  def beams(project, commit, opts \\ []) do
    folder = Path.join([project.build, "..", "sequent", "against"]) |> Path.expand()
    kept = Path.join(folder, name(project, commit))

    with :ok <- packages_unchanged(project, commit, opts[:current_packages] == true),
         :ok <- local_unchanged(project, commit),
         :ok <-
           if(File.dir?(kept),
             do: :ok,
             else: build(project, commit, folder, kept, Keyword.get(opts, :limit, @limit))
           ) do
      File.touch(kept)
      remove_old(folder, Keyword.get(opts, :keep, @kept))
      {:ok, read(Path.wildcard(Path.join(kept, "*.beam")))}
    end
  end

  @doc "The contents of some `.beam` files."
  @spec read([Path.t()]) :: [binary()]
  def read(paths), do: paths |> Enum.sort() |> Enum.map(&File.read!/1)

  # The compiled code depends on all of these. The last part changes when Sequent stores something else.
  defp name(project, commit),
    do: Enum.join([commit, System.version(), System.otp_release(), project.env, "2"], "-")

  # -- Packages ----------------------------------------------------------------------------------

  defp packages_unchanged(_, _, true), do: :ok

  defp packages_unchanged(project, commit, false) do
    with {:ok, path} <- in_repository(project.root, project.lockfile) do
      now = lock(File.read(project.lockfile))
      before = lock(git(project.root, ["show", "#{commit}:#{path}"]))

      names =
        for name <- Enum.uniq(Map.keys(now) ++ Map.keys(before)),
            now[name] != before[name],
            do: name

      if names == [], do: :ok, else: {:error, {:deps_changed, Enum.sort(names)}}
    end
  end

  # `mix.lock` is read as data and not run. A name in an old one may be new to this VM, so names become strings.
  defp lock({:ok, text}) do
    case Code.string_to_quoted(text,
           static_atoms_encoder: fn name, _ -> {:ok, name} end,
           emit_warnings: false,
           columns: false
         ) do
      {:ok, {:%{}, _, packages}} ->
        Map.new(packages, fn {name, entry} ->
          {name, Macro.prewalk(entry, &Macro.update_meta(&1, fn _ -> [] end))}
        end)

      _ ->
        %{}
    end
  end

  defp lock({:error, _}), do: %{}

  # A package in a folder of the same repository changes together with the project, but only one version of it is used.
  defp local_unchanged(project, commit) do
    changed =
      for {package, path} <- project.local,
          {:ok, inside} <- [in_repository(project.root, path)],
          changed?(project.root, commit, inside),
          do: package

    if changed == [], do: :ok, else: {:error, {:local_changed, Enum.sort(changed)}}
  end

  defp changed?(root, commit, path) do
    spec = ":(top)" <> path
    tracked = git(root, ["diff", "--quiet", commit, "--", spec])
    new = git(root, ["ls-files", "--others", "--exclude-standard", "--", spec])
    tracked != {:ok, ""} or new != {:ok, ""}
  end

  defp in_repository(root, path) do
    with {:ok, top} <- git(root, ["rev-parse", "--show-toplevel"]) do
      relative = Path.relative_to(real(path), real(top))

      if Path.type(relative) == :absolute,
        do: {:error, {:git, "#{path} is outside of the repository"}},
        else: {:ok, relative}
    end
  end

  # Git gives paths without links, and on macOS `/tmp` and `/var` are links.
  defp real(path) do
    path = Path.expand(path)
    folder = if File.dir?(path), do: path, else: Path.dirname(path)

    case System.cmd("pwd", ["-P"], cd: folder, stderr_to_stdout: true) do
      {found, 0} ->
        if folder == path,
          do: String.trim(found),
          else: Path.join(String.trim(found), Path.basename(path))

      _ ->
        path
    end
  end

  # -- Compiling ---------------------------------------------------------------------------------

  defp build(project, commit, folder, kept, limit) do
    # What a killed run has left in a folder must not get into this one.
    work = Path.join(folder, "work-#{Command.unused_name()}")
    File.mkdir_p!(work)

    try do
      with {:ok, prefix} <- git(project.root, ["rev-parse", "--show-prefix"]),
           :ok <- write_files(project.root, commit, work),
           source = Path.join([work, "source", prefix]),
           :ok <- project_there(source, prefix),
           :ok <- compile(project, source, work, limit) do
        keep(work, kept, moves(project, prefix, work))
      end
    after
      File.rm_rf!(work)
    end
  end

  defp project_there(source, prefix) do
    if File.regular?(Path.join(source, "mix.exs")),
      do: :ok,
      else: {:error, {:compile, "There is no #{prefix}mix.exs in that version."}}
  end

  # An index of its own, so that the real one is not touched. `git archive` would leave out files with `export-ignore`.
  defp write_files(root, commit, work) do
    source = Path.join(work, "source")
    File.mkdir_p!(source)
    index = [{"GIT_INDEX_FILE", Path.join(work, "index")}]

    with {:ok, top} <- git(root, ["rev-parse", "--show-toplevel"]),
         {:ok, _} <- git(top, ["read-tree", commit], index),
         {:ok, _} <-
           git(top, ["checkout-index", "--all", "--quiet", "--prefix=#{source}/"], index),
         do: :ok
  end

  defp compile(project, source, work, limit) do
    build = Path.join(work, "build")
    names = Path.join(work, "names")
    File.write!(names, source |> names() |> :erlang.term_to_binary())
    lib = Path.join(build, "lib")
    File.mkdir_p!(lib)

    for package <- project.packages,
        existing = Path.join([project.build, "lib", "#{package}"]),
        File.dir?(existing),
        do: File.ln_s!(existing, Path.join(lib, "#{package}"))

    environment = [
      {"MIX_ENV", "#{project.env}"},
      {"MIX_BUILD_PATH", build},
      {"MIX_DEPS_PATH", project.deps},
      {"MIX_EXS", nil}
    ]

    make_atoms =
      "#{inspect(names)} |> File.read!() |> :erlang.binary_to_term() |> Enum.each(&String.to_atom/1)"

    arguments = [
      "-e",
      make_atoms,
      "-S",
      "mix",
      "compile",
      "--no-deps-check",
      "--no-protocol-consolidation",
      "--no-warnings-as-errors"
    ]

    case Command.run(System.find_executable("elixir"), arguments, limit,
           folder: source,
           environment: environment
         ) do
      {:ok, _, 0} ->
        :ok

      {:ok, output, _} ->
        {:error, {:compile, output}}

      {:error, :timeout} ->
        {:error, {:compile, "It was stopped after #{div(limit, 1000)} seconds."}}

      {:error, {:start, reason}} ->
        {:error, {:compile, "Elixir could not be started: #{:file.format_error(reason)}."}}
    end
  end

  # The VM orders the atoms in a small map by when it first saw them. Code that a macro makes from such a map has that order too. Files are
  # compiled side by side, so without this two builds of one commit could differ, and any edit could change the order somewhere else.
  # Here a name stays text, so the atoms are only made in the VM that compiles. See SQ13-R31.
  defp names(source) do
    source
    |> Path.join("**/*.{ex,exs}")
    |> Path.wildcard()
    |> Task.async_stream(&names_in/1, timeout: :infinity, ordered: false)
    |> Enum.flat_map(fn {:ok, names} -> names end)
    |> Enum.uniq()
    # Nothing longer can be an atom.
    |> Enum.filter(&(String.valid?(&1) and length(String.to_charlist(&1)) <= 255))
    |> Enum.sort()
  end

  # Runs in a process of its own, which collects the names. A file with a mistake in it gives those before the mistake.
  defp names_in(file) do
    encoder = fn name, _ ->
      Process.put({:name, name}, true)
      {:ok, name}
    end

    made =
      case Code.string_to_quoted(File.read!(file),
             static_atoms_encoder: encoder,
             emit_warnings: false
           ) do
        {:ok, code} -> code |> Macro.prewalker() |> Enum.flat_map(&made_from/1)
        {:error, _} -> []
      end

    for({{:name, name}, true} <- Process.get(), do: name) ++ made
  end

  # Modules, and the words in `~w(a b)a`.
  defp made_from({:__aliases__, _, parts}) do
    if Enum.all?(parts, &is_binary/1), do: [Enum.join(["Elixir" | parts], ".")], else: []
  end

  defp made_from({_, _, [{:<<>>, _, [text]}, ~c"a"]}) when is_binary(text), do: String.split(text)
  defp made_from(_), do: []

  # What is not a link was compiled here, so it belongs to the project.
  defp keep(work, kept, moves) do
    ready = Path.join(work, "ready")
    File.mkdir_p!(ready)

    for path <- Path.wildcard(Path.join([work, "build", "lib", "*"])),
        match?({:ok, %{type: :directory}}, File.lstat(path)),
        beam <- Path.wildcard(Path.join([path, "ebin", "*.beam"])),
        do:
          beam
          |> File.read!()
          |> relocate(moves)
          |> then(&File.write!(Path.join(ready, Path.basename(beam)), &1))

    case File.rename(ready, kept) do
      :ok ->
        :ok

      # Another run was faster.
      {:error, _} ->
        if File.dir?(kept), do: :ok, else: {:error, {:compile, "#{kept} cannot be written"}}
    end
  end

  # -- Paths in compiled code --------------------------------------------------------------------

  # Code can contain the path of its own source, for example through `__DIR__` or a macro with `location: :keep`. The
  # earlier version was compiled in another folder, which would look like an edit.
  defp moves(project, prefix, work) do
    top = String.replace_suffix(Path.join(project.root, "/"), Path.join(["/", prefix, "/"]), "")

    [
      {Path.join(work, "source"), String.trim_trailing(top, "/")},
      {Path.join(work, "build"), project.build}
    ]
  end

  @doc """
  Changes paths in the stored code of a `.beam` file, as if it had been compiled elsewhere.

  Only the debug information is changed, because everything that looks at the earlier version starts from there. The
  machine code still has the old paths.
  """
  @spec relocate(binary(), [{from :: String.t(), to :: String.t()}]) :: binary()
  def relocate(beam, moves) do
    {:ok, _, chunks} = :beam_lib.all_chunks(beam)

    chunks =
      Enum.map(chunks, fn
        {~c"Dbgi", stored} ->
          {~c"Dbgi",
           stored
           |> :erlang.binary_to_term()
           |> move(moves)
           |> :erlang.term_to_binary([:compressed])}

        chunk ->
          chunk
      end)

    {:ok, relocated} = :beam_lib.build_module(chunks)
    relocated
  end

  defp move(text, moves) when is_binary(text) do
    Enum.reduce(moves, text, fn {from, to}, text -> :binary.replace(text, from, to, [:global]) end)
  end

  defp move([first | _] = list, moves) when is_integer(first) do
    if List.ascii_printable?(list),
      do: list |> List.to_string() |> move(moves) |> String.to_charlist(),
      else: list
  end

  defp move([head | tail], moves), do: [move(head, moves) | move(tail, moves)]

  defp move(tuple, moves) when is_tuple(tuple),
    do: tuple |> Tuple.to_list() |> move_each(moves) |> List.to_tuple()

  defp move(%{} = map, moves), do: map |> Map.to_list() |> move_each(moves) |> Map.new()
  defp move(term, _), do: term

  defp move_each(terms, moves), do: Enum.map(terms, &move(&1, moves))

  # -- Cleaning up -------------------------------------------------------------------------------

  # Only folders with names that this module gives are removed.
  defp remove_old(folder, keep) do
    entries = for name <- File.ls!(folder), do: {name, modified(Path.join(folder, name))}
    versions = for {name, at} <- entries, name =~ ~r/^[0-9a-f]{40,64}-/, do: {name, at}
    old = versions |> Enum.sort_by(&elem(&1, 1), :desc) |> Enum.drop(keep)
    now = System.os_time(:second)

    abandoned =
      for {name, at} <- entries,
          name =~ ~r/^work-[0-9a-f-]+$/,
          now - at > @abandoned,
          do: {name, at}

    for {name, _} <- old ++ abandoned, do: File.rm_rf!(Path.join(folder, name))
    :ok
  end

  defp modified(path) do
    case File.stat(path, time: :posix) do
      {:ok, %{mtime: at}} -> at
      {:error, _} -> 0
    end
  end

  # -- Git ---------------------------------------------------------------------------------------

  # Inside a hook, Git sets these for its own use.
  @unset [{"GIT_DIR", nil}, {"GIT_WORK_TREE", nil}, {"GIT_INDEX_FILE", nil}, {"GIT_PREFIX", nil}]

  defp git(folder, arguments, environment \\ []) do
    options = [cd: folder, env: @unset ++ environment, stderr_to_stdout: true]

    case System.cmd("git", arguments, options) do
      {output, 0} -> {:ok, String.trim_trailing(output, "\n")}
      {output, _} -> {:error, {:git, String.trim(output)}}
    end
  rescue
    ErlangError -> {:error, {:git, "git was not found"}}
  end
end
