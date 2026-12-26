defmodule Sequent.Project do
  @moduledoc """
  What Mix knows about the project in the current folder: where its compiled modules are, and those of its packages.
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
  Compiles the project if that is needed, and says what is there. When `quiet?` is true, what Mix and the project say meanwhile goes to
  standard error.
  """
  @spec current(boolean()) :: {:ok, t()} | {:error, stop() | String.t()}
  def current(quiet? \\ false) do
    if Mix.Project.get() do
      case if(quiet?, do: aside(&compile/0), else: compile()) do
        :ok -> {:ok, read()}
        {:error, message} -> {:error, {:compile, message}}
      end
    else
      {:error, "There is no mix.exs in this folder."}
    end
  end

  defp compile do
    case Mix.Task.run("compile", ["--return-errors"]) do
      {:error, _} -> {:error, "The project does not compile."}
      _ -> :ok
    end
  rescue
    # For example a package that was not fetched. Mix says what to do.
    error in Mix.Error -> {:error, Exception.message(error)}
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
