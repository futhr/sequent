defmodule Sequent.Test.Repository do
  @moduledoc """
  A Git repository with a small Mix project, for tests.

  The history is written with `git fast-import`. That takes one call for all commits, and needs no Git configuration.
  """

  @mix """
  defmodule Shop.MixProject do
    use Mix.Project

    # Sequent is not listed as a package here, so Mix would take it off the code path.
    def project,
      do: [app: :shop, version: "1.0.0", elixir: "~> 1.18", deps: [], prune_code_paths: false]

    def application, do: []
  end
  """

  @type files :: %{String.t() => String.t()}

  @doc """
  Creates a repository in `folder`. `commits` is a list of `{branch, parent, files}`. A parent is the number of an earlier
  commit, counted from 1, or `nil`. The first branch is checked out.
  """
  @spec create(Path.t(), [{String.t(), pos_integer() | nil, files()}]) :: Path.t()
  def create(folder, [{first, _, _} | _] = commits) do
    File.mkdir_p!(folder)
    git(folder, ["init", "--quiet", "--initial-branch=#{first}"])
    stream = Path.join(folder, ".git/stream")
    File.write!(stream, commits |> Enum.with_index(1) |> Enum.map(&commit/1))
    {_, 0} = System.cmd("sh", ["-c", "git fast-import --quiet < .git/stream"], cd: folder)
    git(folder, ["reset", "--quiet", "--hard", first])
    folder
  end

  defp commit({{branch, parent, files}, number}) do
    files = files |> Map.put_new("mix.exs", @mix) |> Map.put_new(".gitignore", "/_build\n")

    [
      "commit refs/heads/#{branch}\nmark :#{number}\n",
      "committer A U Thor <author@example.com> #{1_700_000_000 + number} +0000\n",
      data("commit #{number}"),
      if(parent, do: "from :#{parent}\n", else: ""),
      "deleteall\n",
      for({path, text} <- files, do: ["M 100644 inline #{path}\n", data(text)])
    ]
  end

  defp data(text), do: "data #{byte_size(text)}\n#{text}\n"

  @doc "Runs a Git command in the repository and returns what it printed."
  @spec git(Path.t(), [String.t()]) :: String.t()
  def git(folder, arguments) do
    {output, 0} = System.cmd("git", arguments, cd: folder, stderr_to_stdout: true)
    String.trim(output)
  end

  @doc "What `Sequent.Revision` needs to know about the project in `folder`."
  @spec project(Path.t()) :: Sequent.Revision.project()
  def project(folder) do
    %{
      root: folder,
      lockfile: Path.join(folder, "mix.lock"),
      build: Path.join(folder, "_build/dev"),
      deps: Path.join(folder, "deps"),
      packages: [],
      local: %{},
      env: :dev
    }
  end
end
