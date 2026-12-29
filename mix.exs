defmodule Sequent.MixProject do
  use Mix.Project

  @version "0.1.0-dev.1"
  @source_url "https://github.com/futhr/sequent"
  @source_ref if String.ends_with?(@version, "-dev"), do: "main", else: "v" <> @version
  @docs_url "https://hexdocs.pm/sequent"
  # In the order in which they are read.
  @guides ~w(getting-started writing-contracts extensions reviewing-agent-changes when-it-says-unknown comparing-versions benchmarks)
  @notebooks ~w(first-sweep discount-contract split-cents empty-range inside-a-proof agent-decisions custom-tactics)

  @spec project() :: keyword()
  def project do
    [
      app: :sequent,
      version: @version,
      elixir: "~> 1.18",
      elixirc_paths: elixirc_paths(Mix.env()),
      deps: deps(),
      name: "Sequent",
      source_url: @source_url,
      homepage_url: @source_url,
      description: description(),
      package: package(),
      # Only a checkout includes the specs and research notes.
      docs: &docs/0,
      dialyzer: dialyzer(),
      # Code that a test compiles by itself.
      test_ignore_filters: [~r{^test/fixtures/}],
      test_coverage: [tool: ExCoveralls],
      aliases: aliases()
    ]
  end

  @spec application() :: keyword()
  def application do
    [extra_applications: [:mix, :crypto, :inets, :ssl, :public_key]]
  end

  @spec cli() :: keyword()
  def cli do
    [
      preferred_envs: [
        check: :test,
        ci: :test,
        precommit: :test,
        "release.check": :test,
        "test.cover": :test,
        "test.soundness": :test,
        "test.slow": :test,
        coveralls: :test,
        "coveralls.html": :test,
        "coveralls.json": :test,
        "coveralls.cobertura": :test
      ]
    ]
  end

  defp elixirc_paths(:test), do: ["lib", "test/support"]
  defp elixirc_paths(_), do: ["lib"]

  defp deps do
    [
      # Measures proof stages and generates the benchmark page for HexDocs.
      {:benchee, "~> 1.5", only: [:dev, :test], runtime: false},
      {:credo, "~> 1.7", only: [:dev, :test], runtime: false},
      {:dialyxir, "~> 1.4", only: [:dev, :test], runtime: false},
      {:doctor, "~> 0.23", only: [:dev, :test], runtime: false},
      {:ex_check, "~> 0.17", only: [:dev, :test], runtime: false},
      {:ex_doc, "~> 0.40", only: [:dev, :test], runtime: false},
      # Produce local HTML and a Cobertura report for Codecov with the same exclusions.
      {:excoveralls, "~> 0.18.5", only: :test, runtime: false},
      # Prepare local version commits and tags, including in the release rehearsal.
      {:git_ops, "~> 2.13.0", only: [:dev, :test], runtime: false},
      {:mix_audit, "~> 2.1", only: [:dev, :test], runtime: false},
      # Validate the rules that downstream projects import from the Hex package.
      {:usage_rules, "~> 1.3", only: :dev, runtime: false}
    ]
  end

  defp description do
    "Formal verification for Elixir developers and coding agents, with replayable counterexamples."
  end

  defp package do
    [
      licenses: ["Apache-2.0"],
      maintainers: ["Tobias Bohwalli"],
      links: %{
        "GitHub" => @source_url,
        "Issues" => @source_url <> "/issues",
        "Changelog" => @source_url <> "/blob/#{@source_ref}/CHANGELOG.md",
        "Documentation" => @docs_url,
        "Architecture" => @docs_url <> "/architecture.html",
        "Benchmarks" => @docs_url <> "/benchmarks.html",
        "Livebooks" => @source_url <> "/tree/#{@source_ref}/notebooks"
      },
      files: ~w[lib priv/cpc guides notebooks .formatter.exs mix.exs README.md docs/README.md
           usage-rules.md CHANGELOG.md LICENSE NOTICE SECURITY.md]
    ]
  end

  defp docs do
    Code.require_file("bin/doc_markdown.exs", __DIR__)

    [
      markdown_processor: Sequent.DocMarkdown,
      source_ref: @source_ref,
      main: "readme",
      formatters: ["html"],
      filter_modules: fn module, _metadata ->
        not String.starts_with?(Atom.to_string(module), "Elixir.Sequent.Test.")
      end,
      assets: %{"docs/assets" => "assets"},
      before_closing_head_tag: %{html: ~s(<script defer src="assets/diagrams.js"></script>)},
      extras:
        [
          "README.md": [title: "Overview"],
          "docs/README.md": [title: "Architecture", filename: "architecture"]
        ] ++
          Enum.map(@guides, &"guides/#{&1}.md") ++
          Enum.map(@notebooks, &"notebooks/#{&1}.livemd") ++
          documents("docs/specs", "Specs") ++
          documents("docs/research", "Research notes") ++
          ["docs/tasks/sequent-tasks.md": [title: "Tasks"]] ++
          ["usage-rules.md": [title: "Usage rules"]] ++
          ["CHANGELOG.md", "CONTRIBUTING.md", "SECURITY.md", LICENSE: [title: "License"]],
      groups_for_modules: [
        "Writing checks": [Sequent, Sequent.ExUnit],
        Extensions: [
          Sequent.Extension,
          Sequent.Tactic,
          Sequent.DecisionModel,
          Sequent.ProofAdvisor,
          Sequent.Estimator
        ],
        "Comparing revisions": ~r/^Sequent\.(Against|Identity|Longhand|Revision)\b/,
        "Contracts and claims":
          ~r/^Sequent\.(Check|Claim|ClaimSet|Contract|Goal|Laws|Modelled|Sweep|Twin)\b/,
        "Reading code": ~r/^Sequent\.(Calls|Library|Program|Protocols|Purity|Reader|Returning)\b/,
        "Symbolic evaluation": ~r/^Sequent\.(Eval|Errors|Models|Primitives|State|Types|Value)\b/,
        "Proof search": ~r/^Sequent\.(Facts|Induction|Short|Specs|Termination)\b/,
        "Solver and certificates": ~r/^Sequent\.(Engine|Problem|Term)\b/,
        "Running examples": ~r/^Sequent\.(Candidate|Generate|Peer|Runner|Shapes|Size|Trial)\b/,
        "Incremental checks": ~r/^Sequent\.(Cache|Index|Reads|Rows|Store|Watch)\b/,
        "Project and reports": ~r/^Sequent\./
      ],
      groups_for_extras: [
        Guides: ~r/guides/,
        Livebooks: ~r"^notebooks/",
        Specs: ~r"docs/specs",
        Research: ~r"docs/research"
      ]
    ]
  end

  # Give each folder's README a stable page name for links from other guides.
  defp documents(folder, title) do
    [index | files] =
      folder
      |> Path.join("*.md")
      |> Path.wildcard()
      |> Enum.sort_by(&(Path.basename(&1) != "README.md"))

    [
      {String.to_atom(index),
       [title: title, filename: String.replace(title, " ", "-") |> String.downcase()]}
      | files
    ]
  end

  defp dialyzer do
    [
      plt_add_apps: [:mix, :ex_unit, :inets, :public_key],
      plt_local_path: "_build/plts",
      flags: [:error_handling]
    ]
  end

  defp aliases do
    [
      bench: ["run -r bench/performance.exs -e Sequent.Bench.Performance.run()"],
      # ExCheck reports a failed check when its VM exits. Wait for that status before packaging.
      ci: ["cmd mix check --no-retry", "hex.build"],
      precommit: ["check"],
      release: ["run --no-start bin/release.exs"],
      # In `mix check` a finding of the audits is only a warning. A release does not go out with one.
      "release.check": [
        "ci",
        "cmd mix deps.audit",
        "cmd mix hex.audit",
        "cmd mix test --only slow"
      ],
      "release.dry_run": ["release --dry-run"],
      "release.review": &review_release/1,
      "release.verify": &verify_release/1,
      "test.cover": ["coveralls.cobertura"],
      "test.soundness": ["test --only soundness"],
      "test.slow": ["test --only slow"],
      setup: ["deps.get", "compile", "sequent.setup"],
      lint: ["format --check-formatted", "credo --strict", "dialyzer"]
    ]
  end

  defp verify_release(["v" <> @version]) do
    case Version.parse!(@version) do
      %Version{pre: [], build: nil} -> review_release([])
      %Version{pre: ["dev", n], build: nil} when is_integer(n) and n > 0 -> :ok
      _ -> invalid_release!()
    end
  end

  defp verify_release(_args), do: invalid_release!()

  defp invalid_release! do
    Mix.raise("Expected a stable or numbered dev tag matching mix.exs (v#{@version}).")
  end

  defp review_release([]) do
    Code.eval_file("bin/release_review.exs")
    :ok
  end
end
