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
      "bin/release_review.exs" => File.read!("bin/release_review.exs"),
      "lib/example.ex" => "defmodule Example do\nend\n",
      "priv/cpc/sample" => "rules",
      "docs/research/R.99-comparison.md" => "# Example comparison\n",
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

  defp evidence(dir) do
    {output, 1} = review(dir)
    [_, source] = Regex.run(~r/Source: ([a-f0-9]{64})/, output)

    %{
      "source" => source,
      "report" => "R.99-comparison.md",
      "reviewer" => "Example reviewer",
      "versions" => %{"sequent" => "candidate", "lynx" => "fixture"},
      "repeatable" => true,
      "incorrect" => 0,
      "cases" =>
        for i <- 1..20 do
          %{
            "id" => "case-#{i}",
            "sequent" => ["proved", "refuted"],
            "lynx" => ["manual", "refuted"]
          }
        end
    }
  end

  defp record(dir, review) do
    File.mkdir_p!(Path.join(dir, "bench"))
    File.write!(Path.join(dir, "bench/release-review.json"), JSON.encode!(review))
    git(dir, ~w(add bench/release-review.json))
    git(dir, ["commit", "-m", "bench: record review"])
  end

  test "SQ01-R18 preparation and tag verification both require current evidence", %{tmp_dir: dir} do
    head = git(dir, ~w(rev-parse HEAD))
    assert {output, 1} = release(dir, ["--yes"])
    assert output =~ "Release blocked"
    assert git(dir, ~w(rev-parse HEAD)) == head
    assert git(dir, ~w(tag --list)) == ""

    record(dir, evidence(dir))
    assert {_, 0} = release(dir, ["--yes"])
    File.write!(Path.join(dir, "lib/example.ex"), "\n", [:append])
    git(dir, ["commit", "-am", "fix: change the candidate"])
    assert {_, 1} = verify(dir, "v0.1.0")
    assert {_, 1} = release(dir, ["--yes"])
    assert git(dir, ~w(tag --list)) == "v0.1.0"
  end

  test "SQ12-R15 require the reviewed build settings and a nonempty report", %{
    tmp_dir: dir
  } do
    record(dir, evidence(dir))
    assert {_, 0} = review(dir)

    for file <- ["mix.exs", "config/config.exs"] do
      path = Path.join(dir, file)
      contents = File.read!(path)
      File.write!(path, "\n# A different build\n", [:append])
      assert {_, 1} = review(dir)
      git(dir, ["commit", "-am", "build: change settings"])
      assert {_, 1} = review(dir)
      File.write!(path, contents)
      git(dir, ["commit", "-am", "build: restore settings"])
      assert {_, 0} = review(dir)
    end

    File.write!(Path.join(dir, "docs/research/R.99-comparison.md"), "  \n")
    assert {_, 1} = review(dir)
  end

  test "SQ12-R14 SQ12-R15 a tie or a gain hiding a lost case fails review", %{tmp_dir: dir} do
    review = evidence(dir)
    [first, second | rest] = review["cases"]
    tie = Enum.map(review["cases"], &Map.put(&1, "lynx", &1["sequent"]))
    lost = Map.put(first, "sequent", ["open", "refuted"])
    gained = Map.put(second, "lynx", ["manual", "open"])

    for edit <- [
          %{"cases" => tie},
          %{"cases" => [lost, gained | rest]},
          %{"cases" => [first, first | rest]},
          %{"cases" => [first, Map.put(second, "id", " case-1 ") | rest]},
          %{"cases" => [Map.put(first, "extra", ["proved", "refuted"]), second | rest]},
          %{"cases" => rest},
          %{"incorrect" => 1},
          %{"repeatable" => false},
          %{"report" => "R.99-missing.md"},
          %{"cases" => [Map.delete(first, "lynx"), second | rest]}
        ] do
      record(dir, Map.merge(review, edit))
      assert {_, 1} = release(dir, ["--yes"])
      assert git(dir, ~w(tag --list)) == ""
      assert git(dir, ~w(status --porcelain)) == ""
    end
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
    record(dir, evidence(dir))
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

  test "SQ01-R15 reject unsupported versions even when the tag matches", %{tmp_dir: dir} do
    for version <- ~w(0.1.0-dev 0.1.0-dev.0 0.1.0-dev.x 0.1.0-dev.1+build 0.1.0-rc.1 0.1.0+build) do
      path = Path.join(dir, "mix.exs")

      File.write!(
        path,
        String.replace(File.read!(path), ~r/@version "[^"]+"/, ~s(@version "#{version}"))
      )

      assert {error, 1} = verify(dir, "v" <> version)
      assert error =~ "Expected"
    end
  end

  test "SQ01-R19 a dev tag cannot authorize a stable release", %{tmp_dir: dir} do
    head = git(dir, ~w(rev-parse HEAD))
    assert {preview, 0} = release(dir, ["--dev", "--dry-run"])
    assert preview =~ "v0.1.0-dev.1"
    assert git(dir, ~w(rev-parse HEAD)) == head
    assert git(dir, ~w(status --porcelain)) == ""
    assert git(dir, ~w(tag --list)) == ""

    for n <- [1, 2] do
      version = "0.1.0-dev.#{n}"
      tag = "v" <> version
      assert {_, 0} = release(dir, ["--dev", "--yes"])
      assert git(dir, ["cat-file", "-t", tag]) == "tag"
      assert git(dir, ~w(status --porcelain)) == ""
      assert git(dir, ~w(show HEAD:README.md)) =~ "Pre-release"
      assert git(dir, ~w(show HEAD:notebooks/demo.livemd)) =~ ~s(version = "#{version}")

      for path <- ["README.md", "guides/getting-started.md"] do
        assert git(dir, ["show", "HEAD:#{path}"]) =~ ~s({:sequent, "#{version}", runtime: false})
      end

      assert {_, 0} = verify(dir, tag)
      assert {_, 1} = verify(dir, "v0.1.0")
      assert {_, 1} = verify(dir, "v0.1.0-dev.3")
      assert {error, 1} = release(dir, ["--yes"])
      assert error =~ "Release blocked"
    end

    record(dir, evidence(dir))
    assert {_, 0} = release(dir, ["--yes"])
    assert {_, 0} = verify(dir, "v0.1.0")
    assert git(dir, ~w(show HEAD:README.md)) =~ ~s("~> 0.1.0")
    refute git(dir, ~w(show HEAD:README.md)) =~ "Pre-release"
    notes = git(dir, ~w(show HEAD:CHANGELOG.md))
    assert notes =~ "v0.1.0-dev.1"
    assert notes =~ "v0.1.0-dev.2"
    assert notes =~ "The original notes."
    assert {_, 1} = release(dir, ["--dev", "--yes"])
  end

  test "SQ01-R15 only a matching stable release tag can publish a stable version", %{tmp_dir: dir} do
    record(dir, evidence(dir))
    assert {_, 1} = verify(dir, "v0.1.0-dev")
    assert {_, 0} = release(dir, ["--initial", "--yes"])
    assert {_, 1} = verify(dir, "v0.1.1")
    assert {_, 0} = verify(dir, "v0.1.0")
  end

  defp verify(dir, tag), do: run_mix(dir, ["release.verify", tag])
  defp review(dir), do: run_mix(dir, ["release.review"])

  defp run_mix(dir, args) do
    System.cmd("mix", args,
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
