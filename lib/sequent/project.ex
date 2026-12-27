defmodule Sequent.Project do
  @moduledoc """
  Locates the project’s compiled modules and dependencies through Mix.
  """

  alias Sequent.Engine
  alias Sequent.Engine.Pinned
  alias Sequent.Peer

  @typedoc """
  `beams` are the compiled modules of the project itself, and `libraries` the folders with those of its packages. `local` has
  the packages that are in a folder next to the project, and `answers` is the file in which answers are kept. `sources` are the
  folders with the code, `settings` the files that say how it is compiled, and `compilers` the tasks that do it.
  """
  @type t :: %{
          root: Path.t(),
          lockfile: Path.t(),
          answers: Path.t(),
          build: Path.t(),
          deps: Path.t(),
          packages: [atom()],
          local: %{atom() => Path.t()},
          env: atom(),
          beams: [Path.t()],
          libraries: [Path.t()],
          sources: [Path.t()],
          settings: [Path.t()],
          compilers: [String.t()]
        }

  @typedoc "Why a check could not be done, see `t:Sequent.Answer.kind/0`, and what to tell about it."
  @type stop :: {:setup | :compile | :deps_changed | :internal, iodata()}

  @doc """
  Compiles the project and locates its modules. With `quiet?`, build output
  goes to standard error so that standard output can carry JSON.

  ExUnit uses the build that Mix has loaded. Standalone commands use
  `:checked` to detect source edits Mix can miss, or `:force` to rebuild
  the project even when the previous build matches.
  """
  @spec current(boolean(), :loaded | :checked | :force) ::
          {:ok, t()} | {:error, stop() | String.t()}
  def current(quiet? \\ false, mode \\ :loaded) do
    cond do
      is_nil(Mix.Project.get()) -> {:error, "There is no mix.exs in this folder."}
      quiet? -> aside(fn -> build(mode) end)
      true -> build(mode)
    end
  end

  defp build(:loaded) do
    with :ok <- compile(false), do: {:ok, read()}
  end

  defp build(mode) do
    config = Mix.Project.config()
    apps = Mix.Project.apps_paths()
    configs = configs(apps, config)
    own = if apps, do: Map.keys(apps), else: [config[:app]]
    build = Mix.Project.build_path()
    stamp = Path.join(build, ".sequent-build")

    inputs =
      if mode == :checked,
        do: configs |> sources() |> Mix.Utils.extract_files([:ex, :erl, :hrl]) |> fingerprint()

    force? = mode == :force or not matches?(stamp, inputs, build, own)

    if force?, do: reenable(compilers(configs))

    with :ok <- compile(force?) do
      project = read()
      if force? and mode == :checked, do: File.write!(stamp, inputs <> fingerprint(project.beams))
      {:ok, project}
    end
  end

  # Another Mix command can replace the BEAMs between checks. Only reuse
  # a build when both sides still match the last successful compilation.
  defp matches?(stamp, inputs, build, own) do
    case File.read(stamp) do
      {:ok, <<^inputs::binary-size(32), outputs::binary-size(32)>>} ->
        outputs == fingerprint(beams(build, own))

      _ ->
        false
    end
  end

  defp fingerprint(files) do
    entries = for file <- Enum.sort(files), do: {file, :crypto.hash(:sha256, File.read!(file))}
    :crypto.hash(:sha256, :erlang.term_to_binary(entries))
  end

  defp beams(build, apps) do
    Enum.flat_map(apps, fn app ->
      Path.wildcard(Path.join([build, "lib", Atom.to_string(app), "ebin", "*.beam"]))
    end)
  end

  defp compile(force?) do
    options = if force?, do: ["--force", "--return-errors"], else: ["--return-errors"]

    case Mix.Task.run("compile", options) do
      {:error, _} -> {:error, {:compile, "The project does not compile."}}
      _ -> :ok
    end
  rescue
    # For example a package that was not fetched. Mix says what to do.
    error in Mix.Error -> {:error, {:compile, Exception.message(error)}}
  end

  # Processes that are started meanwhile write to the same place.
  defp aside(fun) do
    leader = Process.group_leader()
    Process.group_leader(self(), Process.whereis(:standard_error))

    try do
      fun.()
    after
      Process.group_leader(self(), leader)
    end
  end

  @doc "Compiles the project once more, after something changed. What is wrong with the code goes to standard error."
  @spec again(t()) :: {:ok, t()} | :error
  def again(project) do
    reenable(project.compilers)

    # Without the first option an implementation of a protocol is compiled against the protocols that this VM has put
    # together already, and there is a warning about it. The last one leaves out old warnings about other files.
    consolidated = Mix.Project.consolidation_path(Mix.Project.config())

    arguments = [
      "--purge-consolidation-path-if-stale",
      consolidated,
      "--return-errors",
      "--no-all-warnings"
    ]

    case Mix.Task.run("compile", arguments) do
      {:error, _} -> :error
      _ -> {:ok, read()}
    end
  end

  # An umbrella is one program: a function in one application can call an edited one in another.
  defp read do
    config = Mix.Project.config()
    build = Mix.Project.build_path()
    umbrella = Mix.Project.apps_paths()
    own = if umbrella, do: Map.keys(umbrella), else: [config[:app]]
    paths = Mix.Project.deps_paths()
    packages = Map.keys(paths) -- own
    scms = Mix.Project.deps_scms()
    configs = configs(umbrella, config)
    folder = &Path.join([build, "lib", "#{&1}", "ebin"])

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
      beams: beams(build, own),
      libraries: packages |> Enum.map(folder) |> Enum.filter(&File.dir?/1),
      sources: sources(configs),
      compilers: compilers(configs),
      settings: ["mix.exs", "mix.lock" | Path.wildcard("config/**/*.exs")]
    }
  end

  defp compilers(configs) do
    for {_, config} <- configs,
        name <- config[:compilers] || Mix.compilers(),
        uniq: true,
        do: "compile.#{name}"
  end

  # In `mix do compile + sequent`, the task has already run in this VM.
  defp reenable(compilers) do
    Enum.each(["compile", "compile.all", "compile.protocols" | compilers], &Mix.Task.reenable/1)
  end

  # The folder of each application, and what its mix.exs says.
  defp configs(nil, config), do: [{".", config}]

  defp configs(apps, _) do
    for {app, path} <- apps,
        do: {path, Mix.Project.in_project(app, path, fn _ -> Mix.Project.config() end)}
  end

  defp sources(configs) do
    for {path, config} <- configs,
        folder <- config[:elixirc_paths] ++ config[:erlc_paths],
        uniq: true,
        do: path |> Path.join(folder) |> Path.expand() |> Path.relative_to_cwd()
  end

  @oldest {"1.18.0", 27}

  @doc """
  Can anything be checked here? Elixir and Erlang/OTP have to be new enough, and the solver and the checker have to be there. If not,
  this says what to do.
  """
  @spec ready() :: :ok | {:error, stop()}
  def ready do
    with :ok <- supported(System.version(), System.otp_release()),
         {:error, problem} <- Engine.ready(),
         do: {:error, stop(problem)}
  end

  @doc """
  Is this version of Elixir and of Erlang/OTP one of those that Sequent can read? What a compiled module looks like depends on both.

      iex> Sequent.Project.supported("1.18.4", "27")
      :ok
      iex> {:error, {:setup, message}} = Sequent.Project.supported("1.17.3", "27")
      iex> message
      "This is Elixir 1.17.3 on Erlang/OTP 27. Sequent needs Elixir 1.18 and Erlang/OTP 27, or later."
  """
  @spec supported(String.t(), String.t()) :: :ok | {:error, stop()}
  def supported(elixir, otp) do
    {oldest_elixir, oldest_otp} = @oldest

    if Version.compare(elixir, oldest_elixir) != :lt and String.to_integer(otp) >= oldest_otp,
      do: :ok,
      else:
        {:error,
         {:setup,
          "This is Elixir #{elixir} on Erlang/OTP #{otp}. Sequent needs Elixir 1.18 and Erlang/OTP 27, or later."}}
  end

  @doc """
  Why a check could not be done, for whatever stands behind an `:error`. A text alone is about the question: an option, a revision or
  a name that does not exist, or a mistake in `.sequent.exs`.
  """
  @spec stop(term()) :: {:usage, iodata()} | stop()
  def stop({kind, message}) when kind in [:setup, :compile, :deps_changed, :internal],
    do: {kind, message}

  def stop(message) when is_binary(message) or is_list(message), do: {:usage, message}
  def stop(problem), do: {:setup, "#{Pinned.explain(problem)}."}

  @doc "Runs something with the second VM that `start` gives, and stops that VM afterwards."
  @spec with_peer((-> {:ok, Peer.t()} | {:error, term()}), (Peer.t() ->
                                                              {:error, term()} | result)) ::
          {:error, stop()} | result
        when result: term()
  def with_peer(start, fun) do
    case start.() do
      {:ok, peer} ->
        try do
          with {:error, problem} <- fun.(peer), do: {:error, stop(problem)}
        after
          Peer.stop(peer)
        end

      {:error, problem} ->
        {:error, {:internal, "The second VM did not start: #{inspect(problem)}"}}
    end
  end
end
