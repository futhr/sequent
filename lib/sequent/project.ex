defmodule Sequent.Project do
  @moduledoc """
  What Mix knows about the project in the current folder: where its compiled modules are, and those of its packages.
  """

  alias Sequent.Engine
  alias Sequent.Peer

  @typedoc """
  `beams` are the compiled modules of the project itself, and `libraries` the folders with those of its packages. `local` has
  the packages that are in a folder next to the project, and `answers` is the file in which answers are kept.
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
          libraries: [Path.t()]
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

  # An umbrella is one program: a function in one application can call an edited one in another.
  defp read do
    config = Mix.Project.config()
    build = Mix.Project.build_path()
    umbrella = Mix.Project.apps_paths()
    own = if umbrella, do: Map.keys(umbrella), else: [config[:app]]
    paths = Mix.Project.deps_paths()
    packages = Map.keys(paths) -- own
    scms = Mix.Project.deps_scms()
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
      libraries: packages |> Enum.map(folder) |> Enum.filter(&File.dir?/1)
    }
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

  @doc "Runs something with a second VM that has the code from these folders, and stops that VM afterwards."
  @spec with_peer([Path.t()], keyword(), (Peer.t() -> {:error, term()} | result)) ::
          {:error, String.t()} | result
        when result: term()
  def with_peer(paths, options, fun) do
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
end
