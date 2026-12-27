# Sequent

Sequent proves things about Elixir functions, automatically. You ask whether an edit changed
behaviour, or you write a contract. The answer is **proved**, **refuted** with an input that fails, or
**unknown** with the reason.

> **Status: before the first release.** Everything on this page works in this repository, but there is no package yet. The
> [task list](docs/tasks/sequent-tasks.md) says what is still missing.

## Did my refactoring change anything?

```text
$ mix sequent --against main
14 functions edited: 10 same, 1 same_if, 1 different, 2 open

different  Price.label/1                                      lib/price.ex:48
  Price.label(%{amount: 5, currency: nil})
    before  returned "5 EUR"
    now     returned "5 "
```

You write nothing for this. The old version is the contract. `same` means proved for every input: the
same result, and the same calls to the outside world in the same order. `different` comes with a call that you
can try. `open` means that the tool could not tell, so you know which functions to read.

**Use it to find differences, not to approve a change.** In refactoring commits of ordinary size it proves few functions
`same`: 25 of 141 in the public libraries that we tuned it on, and 2 of 115 in five others. Most of the rest is `open`. Then it
still runs both versions on the same inputs, and tells you how many agreed. No `same` was ever contradicted when both versions ran.
[The details](docs/research/R.17-comparing-versions-held-out.md) include how our own measure misled us at first.

## Does this code keep its promise?

```elixir
defmodule Knapsack do
  use Sequent

  @requires limit >= 0
  @ensures Enum.sum(result) <= limit
  @spec pick([pos_integer()], integer()) :: [pos_integer()]
  def pick(sizes, limit)
  def pick([], _), do: []
  def pick([size | rest], limit) when size <= limit, do: [size | pick(rest, limit - size)]
  def pick([_ | rest], limit), do: pick(rest, limit)
end
```

A property test would try some lists. Sequent proves it for all of them. If the code forgets to lower
the limit, it answers `pick([4, 2], 4)`. Contracts are left out of the compiled module, so they cost
nothing in production.

## What to expect

**It is for a few modules, not for all of them.** Money, permissions, sign-off, parsers, rule engines.
In a survey of 192 real bug fixes, a contract could have caught about 7 in 100. Most of the others were
in databases, processes and user interfaces, which Sequent does not cover.

**It says when it does not know.** It reads any module. A part that it does not understand, such as a
message from another process or a call to a database, is treated as "may return anything, or raise",
and the answer names it. Expect many `unknown` and `open` answers.

**It does not ask you to trust the solver.** Each answer from the solver comes with a proof, and a second
program checks it. What remains to be trusted is
[written down](docs/specs/SQ.06-soundness-gates-and-trust.md#trusted-parts).

**It gives the same answer every time.** Limits count steps, not seconds.

## Install

Planned for 0.1: Elixir 1.18 or later on OTP 27 or later, on macOS or Linux.

```elixir
{:sequent, "~> 0.1", only: [:dev, :test], runtime: false}
```

`mix sequent.setup` will then fetch two programs with fixed versions and digests: the solver
[cvc5](https://github.com/cvc5/cvc5) and the proof checker [Ethos](https://github.com/cvc5/ethos),
about 25 MB together. The package is plain Elixir. Nothing has to be compiled for your system.

## Other tools

For processes and GenServers, use [Lynx](https://github.com/josevalim/lynx), where you write the proof
in Lean. To explore a design before there is code, use [Maude](https://maude.cs.illinois.edu). To check
contracts while the program runs, use [Bond](https://hex.pm/packages/bond).

## Try it in Livebook

Run `mix setup` in the Sequent checkout. In [Livebook](https://livebook.dev/), open
a file from `notebooks/` and choose **Evaluate all**. The cells run the examples
on your machine. Each lesson stands on its own.

| Lesson | What to try |
|:-------|:------------|
| [Catch an overdraft](notebooks/first-sweep.livemd) | Replay a call that breaks a typespec. |
| [Put a ceiling on a discount](notebooks/discount-contract.livemd) | Change the permitted percentage and check the price again. |
| [Split a payment](notebooks/split-cents.livemd) | Find the cent that rounding drops, then prove the total adds up. |
| [Find an impossible precondition](notebooks/empty-range.livemd) | See why Sequent refuses to prove a claim with no valid inputs. |
| [Follow a proof to Ethos](notebooks/inside-a-proof.livemd) | Compare two bounds and inspect the question sent to cvc5. |

If you opened a copy from HexDocs, set `SEQUENT_PATH` to the absolute path of your
checkout before starting Livebook, or set `root` in the setup cell.

## Guides

1. [Getting started](guides/getting-started.md): install it, write a contract, read the answer.
2. [Writing contracts](guides/writing-contracts.md): every kind of contract, with examples that are proved.
3. [When it says unknown](guides/when-it-says-unknown.md): what stood in the way, and what helps.
4. [Comparing two versions](guides/comparing-versions.md): what an edit changed.

## Where to read more

- [Benchmarks](guides/benchmarks.md) show timings for each stage, including proof generation and checking. Run `mix bench` in this checkout to regenerate the page.

| Question | Document |
|----------|----------|
| What does `proved` mean exactly? | [SQ.01](docs/specs/SQ.01-scope-and-verdicts.md) |
| How does comparing two versions work? | [SQ.13](docs/specs/SQ.13-same-behaviour.md) |
| Where does it help, and where not? | [R.08](docs/research/R.08-where-it-helps.md) |
| How was it made to fail, and what did that change? | [R.07](docs/research/R.07-attack-on-the-prototype.md) |
| What will be built, and when does it stop? | [Tasks](docs/tasks/sequent-tasks.md) |
| How can I help? | [Contributing](CONTRIBUTING.md) |

## The name

In logic, a *sequent* says: from these assumptions, this follows. That is what every answer here says,
assumptions included.

## Licence

[Apache-2.0](LICENSE).
