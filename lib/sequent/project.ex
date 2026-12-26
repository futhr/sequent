defmodule Sequent.Project do
  @moduledoc """
  What Mix knows about the project in the current folder: where its compiled modules are, and those of its packages.
  """

  alias Sequent.Engine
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

  @doc "Compiles the project if that is needed, and says what is there."
  @spec current() :: {:ok, t()} | {:error, String.t()}
  def current do
    if Mix.Project.get() do
      Mix.Task.run("compile")
      {:ok, read()}
    else
      {:error, "There is no mix.exs in this folder."}
    end
  end

  @doc "Compiles the project once more, after something changed. What is wrong with the code goes to standard error."
  @spec again(t()) :: {:ok, t()} | :error
  def again(project) do
    # A task runs once in a VM. Forgetting all of them works too, but then Mix looks at each package again.
    Enum.each(
      ["compile", "compile.all", "compile.protocols" | project.compilers],
      &Mix.Task.reenable/1
    )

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
      beams: Enum.flat_map(own, &(&1 |> folder.() |> Path.join("*.beam") |> Path.wildcard())),
      libraries: packages |> Enum.map(folder) |> Enum.filter(&File.dir?/1),
      sources: sources(configs),
      compilers:
        for(
          {_, config} <- configs,
          name <- config[:compilers] || Mix.compilers(),
          uniq: true,
          do: "compile.#{name}"
        ),
      settings: ["mix.exs", "mix.lock" | Path.wildcard("config/**/*.exs")]
    }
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

  @doc "Are the solver and the checker there? If not, this says what to do."
  @spec ready() :: :ok | {:error, String.t()}
  def ready do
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

  @doc "Runs something with the second VM that `start` gives, and stops that VM afterwards."
  @spec with_peer((-> {:ok, Peer.t()} | {:error, term()}), (Peer.t() ->
                                                              {:error, term()} | result)) ::
          {:error, String.t()} | result
        when result: term()
  def with_peer(start, fun) do
    case start.() do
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
end
