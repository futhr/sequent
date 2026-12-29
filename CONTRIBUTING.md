# Contributing

A false law reported as `proved` or a behaviour change reported as `same` takes
priority over every other issue. Include the smallest example you can reproduce.

Use the [architecture index](docs/README.md#find-a-code-path) to find the modules
and specs behind a command. Keep its flow diagrams in sync with the code.

## Setup

You need Elixir 1.18 or later on OTP 27 or later, on macOS or Linux.

```bash
mix setup    # dependencies, then the solver and the proof checker
mix test
```

`mix setup` ends by running `mix sequent.setup`. It downloads cvc5 and Ethos
and checks their digests. To reuse local copies, set `SEQUENT_CVC5` and
`SEQUENT_ETHOS` to their paths.

## Before you open a pull request

```bash
mix check
```

Run the relevant test file as you work. Before you submit a change, `mix check`
compiles with warnings as errors, checks formatting, runs Credo, Dialyzer and
Doctor, audits dependencies, builds the docs and runs the tests with coverage.

A security advisory about a dependency, or a retired one, is printed as a warning
and does not fail `mix check`. `mix release.check` does fail on it.

| Command | What it checks |
|---------|----------------|
| `mix precommit` | Runs the same checks as `mix check`. |
| `mix ci` | Runs `mix check` and builds the Hex archive. |
| `mix test.cover` | Writes `cover/cobertura.xml` and fails below 90% coverage. |
| `mix coveralls.html` | Builds a local report you can browse by file. |
| `mix test.soundness` | Runs the soundness cases without random trials. |
| `mix test.slow` | Runs the additional false laws with renamed functions. |
| `mix docs --warnings-as-errors` | Builds the HexDocs site in `doc/`. |
| `mix usage_rules.validate usage-rules.md` | Checks references in the [usage rules](usage-rules.md) that ship on Hex. |

Run `mix test.soundness` after changing the reader, evaluator, gates, models or
facts. A random trial could refute a claim before the prover sees it.

The coverage report excludes test support and commands exercised in separate
VMs. On pushes to `main`, CI uploads the report to Codecov. Configure the
`CODECOV_TOKEN` repository secret for that upload. Local checks need no token.

## Test the Livebooks

Run `mix test test/sequent/livebooks_test.exs` after editing a lesson. Each notebook
starts in a fresh Elixir process. Its setup cell loads the local checkout and checks
that the pinned programs are available. Run `mix setup` once before the tests.

Keep the first code cell immediately below the title. Use ordinary Elixir cells
so the tests can evaluate them in order. When adding a lesson, link it from the
README, put it in reading order in `mix.exs` and add its expected result to the test.

## Update the benchmark report

On an idle machine, run `mix bench` from the repository root. The command checks the
expected answers and writes [the results](guides/benchmarks.md). Run `mix docs` to
preview the table in HexDocs. Building the docs on its own keeps the recorded measurements.

Compare revisions on the same machine and alternate runs. Check that the solver saw
the same questions and returned the same verdicts before interpreting a timing change.

## Compare the release candidate

The [pilot comparison](docs/research/R.22-verification-for-elixir-agents.md)
shows how to run the same policy in Sequent and Lynx. The release decision
needs a separate study. Have an independent reviewer select at least 20
true properties and their false twins. Freeze the cases and budgets before
running either tool. Follow the [comparison criteria](docs/specs/SQ.12-benchmarks-and-conformance.md#release-comparison).

Run `mix release.review` on the committed candidate. If the review is
missing or stale, the command prints a source digest for `lib`, `priv/cpc`,
`mix.lock`, `config` and `mix.exs`. The digest ignores the version value
that release preparation changes. Record the methods, complete results and reviewer's assessment
in a research note. Include unmatched capabilities, assumptions, time and
memory. A reviewer must judge the evidence, including any manual proofs.

Commit the note and `bench/release-review.json` with these fields.

| Field | Value |
|---|---|
| `source` | Digest of the candidate that actually ran |
| `reviewer`, `report` | Reviewer's name and the note's filename in `docs/research` |
| `versions` | Object mapping `sequent`, `lynx` and every other matched tool to the version tested |
| `repeatable`, `incorrect` | Whether two runs agreed and the number of incorrect Sequent answers |
| `cases` | Array of pairs. Each object has a unique `id` and one two-element array per tool in `versions`. Include no other fields. |

For the true case, record `proved` for an automatic proof, `manual` for a
checked proof with a handwritten argument, or `open`. For the false twin,
record `refuted` for a failure replayed on the VM or `open` otherwise.
A failed proof tactic alone counts as `open`. Report any wrong answer even
if another run corrected it.

The command compares recorded outcomes. It cannot verify the reviewer's
independence or the truth of a submission. Preparing and publishing a stable
release both require this check.

## Prepare a release

The maintainer decides when the [stable release criteria](docs/tasks/sequent-tasks.md#release-criteria)
are met. Work from a clean checkout of `main` with the full tag history.
Run `mix setup` once, then check the candidate.

```console
$ mix release.check
$ mix release --dry-run
$ mix release.review
```

Before a release, start the `Long checks` workflow by hand. It tries new random claims and runs the benchmarks, and can take
three hours. It also runs every Friday, like CI.

`mix release.check` runs CI, the dependency audits as errors, and the slow tests. Inspect the archive with
`mix hex.build --unpack --output tmp/package` and open `doc/index.html` to review the guides and
Livebooks. The preview also runs as `mix release.dry_run`.

Before the first stable release, use `mix release --dev --dry-run` to preview
a development package. Run `mix release --dev` to prepare it. This changes
`0.1.0-dev` to `0.1.0-dev.1`, then increments the last number on each run.
The examples and notebooks pin that exact version. Developers can try it
while the independent comparison is pending. Run the same package and CI
checks for development builds.

In this library, `mix release` prepares a **local** version commit and annotated
tag. It asks for confirmation before writing. The first stable release drops the
development suffix, dates the existing notes and pins the notebooks.
After that, [GitOps](https://hexdocs.pm/git_ops/Mix.Tasks.GitOps.Release.html)
uses Conventional Commits since the previous tag to update the changelog,
`mix.exs`, the installation examples and the notebooks. Preview with
`--no-major` if a breaking change should increment the minor version during 0.x.
Pass the same option when preparing the release.

Review the result with `git show --stat` and `git tag --points-at HEAD`.
Run `mix release.check` again on the tagged commit before publishing.

### Publish to Hex

Before the first release, configure the GitHub environment `hex` with a
`HEX_API_KEY` allowed to publish the package. Configure required reviewers there
if publication needs approval. The [publish workflow](https://github.com/futhr/sequent/actions/workflows/publish.yml)
runs when the maintainer pushes a version tag. It accepts a stable or numbered
development tag matching `mix.exs`, repeats the release checks and publishes the package and HexDocs
together. The API key is available only in the final step.

After publication, check the [Hex package](https://hex.pm/packages/sequent),
the [rendered guides](https://hexdocs.pm/sequent) and a notebook opened outside
the checkout. Its setup cell installs the version that shipped with the notebook.
Once the first stable release is live, replace the README's pre-release badge with
the [Hex version badge](https://img.shields.io/hexpm/v/sequent.svg) linked to
the package and point the docs badge at HexDocs.

## How the work is organised

The [specs](docs/specs/README.md) say what the code must do. If you want to change behaviour, change the
spec in the same pull request. Requirements have numbers such as `SQ07-R9`, and tests name the ones
they cover. The [research notes](docs/research/README.md) say why something is the way it is. The
[task list](docs/tasks/sequent-tasks.md) says what comes next.

## When Sequent is wrong

A wrong `proved` or a wrong `same` is the worst defect this project can have. If you find one, or your
change causes one:

1. Reduce it to a small law or edit, with an input that shows it is false.
2. Add it to the traps, together with a version that is true.
3. See it fail.
4. Then fix the cause, not the one case.

The changelog entry says which versions were affected and what the wrong claims looked like, so that
people can check theirs again. If you think it can be used to do harm, read
[SECURITY.md](SECURITY.md) first.

## Tests with other people's code

Write your own small functions for tests. To measure something on a public library, fetch it at a fixed
commit, as [SQ.12](docs/specs/SQ.12-benchmarks-and-conformance.md) describes. Do not copy its code into
this repository, and never add code or names from a private project.

## Commits

We use [Conventional Commits](https://www.conventionalcommits.org/): `feat`, `fix`, `docs`, `test`,
`refactor`, `perf`, `chore`, with an optional scope such as `feat(reader)`. One commit is one idea,
and its message is one line of at most 70 characters, prefix included, without a body. Mark a breaking change with `!`, as in `feat(report)!: ...`. The reason for
a change belongs in the spec, the changelog or a comment. Commit under your own name, without "generated with" lines or
tools as co-authors.
