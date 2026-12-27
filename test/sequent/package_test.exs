defmodule Sequent.PackageTest do
  @moduledoc "What a project gets when it adds Sequent: no other package, no process, and files that belong there."
  use ExUnit.Case, async: true

  alias Sequent.Engine.Pinned

  test "SQ01-R16 the README links to the builds that setup verifies" do
    readme = File.read!("README.md")

    for {tool, name} <- [cvc5: "cvc5", ethos: "Ethos"] do
      version = Pinned.version(tool)
      release = "https://github.com/cvc5/#{tool}/releases/tag/#{tool}-#{version}"
      assert readme =~ "https://img.shields.io/badge/#{name}-#{version}-"
      assert readme =~ "](#{release})"
    end
  end

  test "SQ01-R17 the same usage rules ship on Hex and HexDocs" do
    config = Mix.Project.config()
    assert "usage-rules.md" in config[:package][:files]
    assert {:"usage-rules.md", [title: "Usage rules"]} in config[:docs].()[:extras]
  end

  test "SQ09-R32 the architecture index ships on Hex and has its own page in HexDocs" do
    config = Mix.Project.config()
    docs = config[:docs].()
    assert "docs/README.md" in config[:package][:files]
    assert {_, options} = List.keyfind(docs[:extras], :"docs/README.md", 0)
    assert options[:filename] == "architecture"
    assert docs[:before_closing_head_tag][:html] =~ "diagrams.js"
    assert File.regular?(Path.join("docs/assets", "diagrams.js"))
  end

  test "it brings no other package and starts nothing" do
    config = Mix.Project.config()

    for {name, _, options} <- config[:deps] do
      assert options[:only] in [:dev, :test, [:dev, :test]], inspect(name)
      assert options[:runtime] == false, inspect(name)
    end

    assert Application.spec(:sequent, :mod) == []
    assert Application.spec(:sequent, :registered) == []

    # Everything that it needs comes with Elixir and Erlang/OTP.
    own = [:kernel, :stdlib, :elixir, :mix, :crypto, :inets, :ssl, :public_key]
    assert Application.spec(:sequent, :applications) -- own == []
  end

  test "SQ01-R12 the CI coverage report enforces the project minimum" do
    settings = File.read!("coveralls.json") |> JSON.decode!()
    assert settings["coverage_options"]["minimum_coverage"] == 90
    assert Mix.Project.config()[:test_coverage][:tool] == ExCoveralls
    assert Mix.Project.config()[:aliases][:"test.cover"] == ["coveralls.cobertura"]
  end

  test "SQ01-R14 HexDocs omits fixtures compiled in the test environment" do
    include? = Mix.Project.config()[:docs].()[:filter_modules]
    assert include?.(Sequent, %{})
    assert include?.(Mix.Tasks.Sequent, %{})
    refute include?.(Sequent.Test.Laws, %{})
    refute include?.(Sequent.Test.Language.Point, %{})
  end

  test "SQ01-R14 the package and docs point to the source for this version" do
    config = Mix.Project.config()
    repo = "https://github.com/futhr/sequent"

    ref =
      if String.ends_with?(config[:version], "-dev"), do: "main", else: "v" <> config[:version]

    assert config[:source_url] == repo
    assert config[:homepage_url] == repo
    assert config[:docs].()[:source_ref] == ref
    assert config[:package][:links]["GitHub"] == repo
    assert config[:package][:links]["Issues"] == repo <> "/issues"
    assert config[:package][:links]["Changelog"] == repo <> "/blob/#{ref}/CHANGELOG.md"
    assert config[:package][:links]["Documentation"] == "https://hexdocs.pm/sequent"
  end

  @tag :tmp_dir
  test "SQ01-R11 compiles in production with only the packaged files", %{tmp_dir: folder} do
    for pattern <- Mix.Project.config()[:package][:files],
        file <- Path.wildcard(pattern, match_dot: true) do
      File.mkdir_p!(Path.join(folder, Path.dirname(file)))
      File.cp_r!(file, Path.join(folder, file))
    end

    {output, status} =
      System.cmd("mix", ["compile", "--warnings-as-errors"],
        cd: folder,
        env: [{"MIX_ENV", "prod"}, {"MIX_BUILD_PATH", nil}, {"MIX_DEPS_PATH", nil}],
        stderr_to_stdout: true
      )

    assert status == 0, output
    assert File.regular?(Path.join(folder, "_build/prod/lib/sequent/ebin/sequent.app"))
  end

  test "it has the code, the rules of the checker and the guides, and nothing private" do
    patterns = Mix.Project.config()[:package][:files]
    files = for pattern <- patterns, file <- Path.wildcard(pattern, match_dot: true), do: file
    assert length(files) == length(patterns)

    for needed <- ~w[lib priv/cpc guides notebooks README.md LICENSE NOTICE CHANGELOG.md mix.exs],
        do: assert(needed in files)

    for private <- ~w[test bench docs .github .agents], do: refute(private in files)
    # cvc5 has its own licence, and it goes along with the rules.
    assert Path.wildcard("priv/cpc/**/{COPYING,LICENSE}*") != []
  end
end
