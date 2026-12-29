# Sequent

[![Pre-release](https://img.shields.io/badge/pre--release-536479.svg)](#installation)
[![Docs](https://img.shields.io/badge/docs-68487f.svg)](guides/getting-started.md)
[![CI](https://github.com/futhr/sequent/actions/workflows/ci.yml/badge.svg?branch=main)](https://github.com/futhr/sequent/actions/workflows/ci.yml)
[![Coverage](https://codecov.io/gh/futhr/sequent/branch/main/graph/badge.svg)](https://codecov.io/gh/futhr/sequent)
[![License](https://img.shields.io/badge/license-Apache--2.0-blue.svg)](LICENSE)
[![cvc5 1.5.0](https://img.shields.io/badge/cvc5-1.5.0-315a93.svg)](https://github.com/cvc5/cvc5/releases/tag/cvc5-1.5.0)
[![Ethos 0.3.0](https://img.shields.io/badge/Ethos-0.3.0-276758.svg)](https://github.com/cvc5/ethos/releases/tag/ethos-0.3.0)

**Formal verification for Elixir developers and coding agents.**

Write the rule a patch must preserve. Sequent checks the compiled Elixir
against that rule in development or CI. A proof covers every allowed input. A refutation gives
you a call that failed on the BEAM. When Sequent can't decide, it tells
you where the proof stopped.

[Install from source](#install-from-source) · [Try a refund policy](notebooks/agent-decisions.livemd) · [Review an agent's patch](guides/reviewing-agent-changes.md) · [How proofs work](#how-sequent-proves-a-contract)

## Can an approval override eligibility?

A shop pays a refund exactly when the customer is eligible **and** a
support agent approves. The application turns the agent's reply into one
of four labels. A timeout becomes `:unavailable`.

<!-- some of these are refuted -->
```elixir
defmodule Refund do
  use Sequent

  @ensures (result == :pay) == (eligible and decision == :approve)
  @spec decide(boolean(), :approve | :review | :deny | :unavailable) :: :pay | :hold
  def decide(eligible, decision)
  def decide(_, :approve), do: :pay
  def decide(_, _), do: :hold
end
```

Run `mix sequent --all`. The first clause ignores eligibility.

> **Refuted** · `Refund.decide(false, :approve)` returned `:pay`.

Change the paying clause and run the check again.

```elixir
def decide(true, :approve), do: :pay
```

Now the contract holds for all eight combinations. Equality matters here.
A rule that only forbids incorrect payments would let the shop refuse
everyone. [Try both rules in Livebook](notebooks/agent-decisions.livemd).

The model can give a different answer on every request. Sequent checks
the deterministic Elixir function for every label. The quality of
the recommendation, the code that parses it and the payment itself are
outside this proof. No model or API key is needed.

## Check a patch from a coding agent

A patch can make a failing check pass by weakening the contract. Review
the requirement first. From a trusted build, run
`mix sequent --fresh --format json` and keep the final `claims_digest`
in a CI variable the patch cannot change.

```console
$ mix sequent --fresh --format json --expect-claims "$REVIEWED_CLAIMS"
```

Require exit 0 and `"claims_match": true`. Removing a claim or narrowing
its input type fails the review even when the remaining claims pass.
The digest covers declarations. To protect a reference implementation,
include `--pin-module` on both runs. Only check code you trust to compile.

[Work through an intentional policy change](guides/reviewing-agent-changes.md)
where an agent can raise an order limit only for approved jobs.

## Installation

> **Pre-release** · Use this development build for evaluation. The independent
> comparison required for a [stable release](docs/tasks/sequent-tasks.md#release-criteria) is pending.

Use Elixir 1.18 or later and Erlang/OTP 27 or later on Linux or macOS.
To install this version from [Hex](https://hex.pm/packages/sequent), add Sequent to `deps/0` in `mix.exs`.

```elixir
{:sequent, "0.1.0-dev.1", runtime: false}
```

### Install from source

With the checkout next to your project, use this entry instead.

```elixir
{:sequent, path: "../sequent", runtime: false}
```

### Run the first check

Keep Sequent available at compile time in every environment that compiles a module with
`use Sequent`. If you only run the sweep or compare revisions, you can add `only: [:dev, :test]`.

```console
$ mix deps.get
$ mix sequent.setup
$ mix sequent --sweep
```

Setup downloads [cvc5](https://github.com/cvc5/cvc5) and [Ethos](https://github.com/cvc5/ethos)
and checks both files against pinned digests. Sequent runs them as separate programs.

**Check code you trust to compile.** Sequent tries inputs on functions it identifies as pure.
Comparing revisions also runs the earlier revision's build configuration and macros.
[What runs on your machine](SECURITY.md#what-sequent-does-on-your-machine)

## Choose a check

| I want to… | Run | Read |
|:-----------|:----|:-----|
| Find a change in behaviour | `mix sequent --against main` | [Compare two versions](guides/comparing-versions.md) |
| Check public functions with a `@spec` | `mix sequent --sweep` | [Start with existing code](guides/getting-started.md#start-with-existing-code) |
| Check contracts and laws | `mix sequent --all` | [Write contracts](guides/writing-contracts.md) |
| Understand an unfinished proof | `mix sequent --explain Knapsack.pick/2` | [Investigate an unknown](guides/when-it-says-unknown.md) |

## Try it in Livebook

[![Run in Livebook](https://livebook.dev/badge/v1/blue.svg)](https://livebook.dev/run?url=https%3A%2F%2Fgithub.com%2Ffuthr%2Fsequent%2Fblob%2Fmain%2Fnotebooks%2Ffirst-sweep.livemd)

In a checkout, run `mix setup`, open a file from `notebooks/` and choose
**Evaluate all**. Each lesson runs on your machine and stands on its own.

| Lesson | What to try |
|:-------|:------------|
| [Catch an overdraft](notebooks/first-sweep.livemd) | Replay a call that breaks a typespec. |
| [Put a ceiling on a discount](notebooks/discount-contract.livemd) | Change the permitted percentage and check the price again. |
| [Split a payment](notebooks/split-cents.livemd) | Find the cent that rounding drops, then prove the total adds up. |
| [Find an impossible precondition](notebooks/empty-range.livemd) | See why Sequent refuses to prove a claim with no valid inputs. |
| [Follow a proof to Ethos](notebooks/inside-a-proof.livemd) | Compare two bounds and inspect the question sent to cvc5. |
| [Who can get a refund?](notebooks/agent-decisions.livemd) | Check every decision an agent can return and spot a missing requirement. |
| [Write a custom proof tactic](notebooks/custom-tactics.livemd) | Prove two implementations agree for every sequence of ticks and pauses. |

For an unpublished notebook opened outside the checkout, set `SEQUENT_PATH` to
the checkout's absolute path before starting Livebook. A released notebook
can install its matching Hex package and the pinned tools in the setup cell.

## How Sequent proves a contract

One call can disprove a contract. Proving it means covering every allowed input.
Sequent reads the compiled Elixir clauses and represents the arguments symbolically.
For the refund policy, it follows both clauses and checks whether any
allowed input could make the function disagree with the contract.

When a case needs a solver, [cvc5](https://github.com/cvc5/cvc5) searches
for a proof that no such input exists. [Ethos](https://github.com/cvc5/ethos)
checks that proof against the question Sequent wrote. Both run as
[separate programs](docs/research/R.12-separate-program-or-inside-the-vm.md).
The result still depends on how accurately Sequent models the Elixir code.

[Follow a proof in Livebook](notebooks/inside-a-proof.livemd) · [What a proof covers](docs/specs/SQ.01-scope-and-verdicts.md#what-a-proof-means) · [Architecture](docs/README.md)

## Put a limit in a contract

`pick/2` walks through the sizes in order, taking each one that still fits.
The contract asks whether the total can ever exceed the limit.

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

Run `mix sequent --all`. A `proved` answer covers every list of positive integers and
every non-negative limit. Elixir doesn't enforce those input conditions at runtime.
The proof also leaves room for a bad implementation. Returning `[]` every time would
keep the total under the limit.

## Read the result

| Contract verdict | Meaning |
|:-----------------|:--------|
| `proved` | The claim holds for every allowed input, within the [proof model](docs/specs/SQ.01-scope-and-verdicts.md#what-a-proof-means). |
| `proved_if` | The proof depends on the assumptions listed in the report. |
| `proved_if_returns` | The claim holds when the call returns. Check the listed sites and assumptions. |
| `refuted` | A real call broke the claim. |
| `unknown` | Sequent couldn't decide. Passing examples alone can't prove a claim. |
| `aborted` | The check didn't finish. |

For a comparison, `different` identifies a changed result or a removed public function.
`same` covers the result and the sequence of external calls when both versions finish.
It doesn't establish termination or distinguish two exceptions. Review the assumptions
on `same_if` and inspect `open` functions yourself.

Use comparisons to find regressions. In the [held-out study](docs/research/R.17-comparing-versions-held-out.md),
Sequent proved only 2 of 115 edited functions `same` in commits with at most twelve edits.

## Extend a check

If a loop changes state before it recurses, the original law may be too
weak for induction. [Write a tactic in Elixir](notebooks/custom-tactics.livemd)
to propose the extra cases. Sequent checks each step against the law.

[Extension packages](guides/extensions.md) can share function models and
proof tactics. A model that supplies a missing function makes the result
conditional. A prediction from a classifier is ordinary input to the policy.
Check the policy across all replies and measure prediction errors separately.

## Why use Sequent instead of Lynx?

Choose Sequent if you want to check a pure function from its Elixir typespec
or contract and get a failing call back when a patch breaks it. Sequent
searches for the proof. Choose [Lynx](https://github.com/josevalim/lynx)
if you want to write a theorem in Lean or explore how GenServer clients
interleave. Lynx automates several of those concurrency checks.

We [checked the same policy with Sequent, Lynx and Cedar](docs/research/R.22-verification-for-elixir-agents.md#a-policy-change-an-agent-can-review).
When we let an approval override a pause, Sequent returned a failing Elixir
call. Lynx left our Lean proof unfinished. Cedar found a request that
distinguished the two sets of rules.

We also [changed a rule and its implementation together](docs/research/R.27-when-a-patch-changes-its-test.md).
Both tools proved the weaker rule. Sequent rejected the change when the
reviewed claims digest stayed fixed in CI.

## How to evaluate Sequent

- [Proof checks and trusted code](docs/specs/SQ.06-soundness-gates-and-trust.md#trusted-parts) explain what Ethos checks and where a modelling error could affect an answer.
- [Verification for Elixir agents](docs/research/R.22-verification-for-elixir-agents.md) compares the tools and explains where a proof stops when a model supplies advice.
- [Benchmarks](guides/benchmarks.md) show timings for each stage, including proof generation and checking. Run `mix bench` in this checkout to regenerate the page.

## Development

```console
$ mix setup
$ mix test
$ mix check
$ mix docs
```

See [Contributing](CONTRIBUTING.md) for coverage reports, benchmarks and
[release preparation](CONTRIBUTING.md#prepare-a-release).

Projects that use [`usage_rules`](https://hexdocs.pm/usage_rules/) can include
`:sequent` to import the [usage rules](usage-rules.md) from the package.

[Changelog](CHANGELOG.md) · [Issues](https://github.com/futhr/sequent/issues) · [Apache 2.0 licence](LICENSE)
