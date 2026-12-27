defmodule Sequent.ReleaseTest do
  @moduledoc "Rehearses the local release command in a repository with no remotes."
  use ExUnit.Case, async: true

  import Sequent.Test.Repository, only: [git: 2]

  @moduletag :tmp_dir

  setup %{tmp_dir: dir} do
    project =
      String.replace(File.read!("mix.exs"), ~r/@version "[^"]+"/, ~s(@version "0.1.0-dev"))

    install = ~s({:sequent, "~> 0.1.0", runtime: false})

    files = %{
      "mix.exs" => project,
      "mix.lock" => File.read!("mix.lock"),
      "config/config.exs" => File.read!("config/config.exs"),
      "bin/release.exs" => File.read!("bin/release.exs"),
      "README.md" => "# Example\n\n> **Pre-release** · Read the guide.\n\n#{install}\n",
      "guides/getting-started.md" => install <> "\n",
      "notebooks/demo.livemd" => ~s(version = "0.1.0-dev"),
      "CHANGELOG.md" =>
        "# Changelog\n\n<!-- changelog -->\n\n## Unreleased\n\nThe original notes.\n"
    }

    Sequent.Test.Repository.create(dir, [{"main", nil, files}])
    git(dir, ["config", "user.name", "A U Thor"])
    git(dir, ~w(config user.email author@example.com))
    git(dir, ~w(config commit.gpgsign false))
    git(dir, ~w(config tag.gpgsign false))
    :ok
  end

  test "SQ01-R13 preview and a refused release leave the tree and refs alone", %{tmp_dir: dir} do
    head = git(dir, ~w(rev-parse HEAD))
    assert {preview, 0} = release(dir, ["--dry-run"])
    assert preview =~ "v0.1.0"
    assert git(dir, ~w(status --porcelain)) == ""

    File.write!(Path.join(dir, "README.md"), "work in progress")
    assert {error, 1} = release(dir, ["--yes"])
    assert error =~ "clean"
    assert File.read!(Path.join(dir, "README.md")) == "work in progress"
    assert git(dir, ~w(rev-parse HEAD)) == head
    assert git(dir, ~w(tag --list)) == ""
  end

  test "SQ01-R13 preserve the first notes and use GitOps for the next patch", %{tmp_dir: dir} do
    assert {_, 0} = release(dir, ["--yes"])
    assert git(dir, ~w(cat-file -t v0.1.0)) == "tag"
    assert git(dir, ~w(show v0.1.0:mix.exs)) =~ ~s(@version "0.1.0")
    assert git(dir, ~w(show v0.1.0:notebooks/demo.livemd)) == ~s(version = "0.1.0")
    refute git(dir, ~w(show v0.1.0:README.md)) =~ "Pre-release"
    git(dir, ["commit", "--allow-empty", "-m", "fix(report): keep every reason"])

    assert {preview, 0} = release(dir, ["--dry-run"])
    assert preview =~ "0.1.1"
    assert git(dir, ~w(status --porcelain)) == ""
    assert git(dir, ~w(tag --list)) == "v0.1.0"
    assert {_, 0} = release(dir, ["--yes"])
    assert git(dir, ~w(cat-file -t v0.1.1)) == "tag"
    assert git(dir, ~w(show v0.1.1:mix.exs)) =~ ~s(@version "0.1.1")
    assert git(dir, ~w(show v0.1.1:notebooks/demo.livemd)) == ~s(version = "0.1.1")

    for path <- ["README.md", "guides/getting-started.md"] do
      assert git(dir, ["show", "v0.1.1:#{path}"]) =~ ~s("~> 0.1.1")
    end

    notes = git(dir, ~w(show v0.1.1:CHANGELOG.md))
    assert notes =~ "v0.1.0...v0.1.1"
    assert notes =~ "keep every reason"
    assert notes =~ "The original notes."
    assert git(dir, ~w(status --porcelain)) == ""
  end

  test "SQ01-R15 only a matching stable release tag can be published", %{tmp_dir: dir} do
    assert {_, 1} = verify(dir, "v0.1.0-dev")
    assert {_, 0} = release(dir, ["--initial", "--yes"])
    assert {_, 1} = verify(dir, "v0.1.1")
    assert {_, 0} = verify(dir, "v0.1.0")
  end

  defp verify(dir, tag) do
    System.cmd("mix", ["release.verify", tag],
      cd: dir,
      env: [{"MIX_ENV", "test"}, {"ERL_FLAGS", "+S 2:2"}],
      stderr_to_stdout: true
    )
  end

  defp release(dir, flags) do
    # Reuse the compiled tools. The fixture has its own mix.exs and Git history.
    System.cmd("mix", ~w(run --no-start --no-compile --no-deps-check bin/release.exs) ++ flags,
      cd: dir,
      env: [
        {"MIX_ENV", "test"},
        {"MIX_BUILD_PATH", Mix.Project.build_path()},
        {"MIX_DEPS_PATH", Mix.Project.deps_path()},
        {"ERL_FLAGS", "+S 2:2"}
      ],
      stderr_to_stdout: true
    )
  end
end
