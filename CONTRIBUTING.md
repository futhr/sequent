# Contributing

A false law reported as `proved` or a behaviour change reported as `same` takes
priority over every other issue. Include the smallest example you can reproduce.

## Setup

You need Elixir 1.18 or later on OTP 27 or later, on macOS or Linux.

```bash
mix setup    # dependencies, then the solver and the proof checker
mix test
```

`mix setup` ends by running `mix sequent.setup`. It downloads cvc5 and Ethos and checks their digests. If you already have the same files, point `SEQUENT_CVC5` and `SEQUENT_ETHOS` to
them.

## Before you open a pull request

```bash
mix check
```

It compiles without warnings, checks the format, runs Credo, Dialyzer and Doctor, looks for known
holes in the dependencies, checks the documents, builds the docs, and runs the tests with coverage. While you work, run the test file for the
part you change.

If you changed how code is read, a gate, a model of a function, or a fact, also run the soundness
sets on their own:

```bash
mix test --only soundness
```

The proof tests disable random trials so a quick refutation cannot hide an error in the prover.
Run `mix test --only slow` for the additional false laws with renamed functions.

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
