# Getting started

Use Sequent to check that an Elixir function keeps a promise after an edit.
Start with a sweep of one file. Then write a contract and use a failing call
to fix the implementation or clarify which inputs the caller can send.

If you're reviewing a coding agent's patch, see
[how to keep the requirement fixed](reviewing-agent-changes.md).

> #### Checking runs your code {: .warning}
>
> Sequent calls functions with random arguments in a second VM. It follows an allowlist
> for pure functions. Only check projects you trust to compile.
>
> `--against` also compiles an earlier version of your project. Its macros and its configuration run
> during compilation.

You can also [try a sweep in Livebook](../notebooks/first-sweep.livemd).
See the [notebook setup instructions](../README.md#try-it-in-livebook) for local and published copies.

## Install

You need Elixir 1.18 or later on OTP 27 or later, on macOS or Linux.

For a published release, add this entry to `deps/0` in your project's `mix.exs`.

```elixir
{:sequent, "~> 0.1.0", runtime: false}
```

Until the first release, put the checkout next to your project and use the local path instead.

```elixir
{:sequent, path: "../sequent", runtime: false}
```

A module that calls `use Sequent` needs the dependency wherever you compile it, including
production. If you only compare revisions or run sweeps, you can add `only: [:dev, :test]`.

```console
$ mix deps.get
$ mix sequent.setup
```

Setup downloads [cvc5](https://github.com/cvc5/cvc5) and
[Ethos](https://github.com/cvc5/ethos), then checks the files against pinned digests.
Later checks reuse the cached programs.

## Start with existing code

Run `mix sequent --sweep lib/depot.ex`, substituting a file in your project. For each
public function with a `@spec`, Sequent checks whether an allowed input can make it raise
and whether the result fits the declared return type.

The sweep also checks the clauses in `case` and `with … else`, even in functions with no
typespec. For example, a caller might handle `:ok` and `:error` while the callee can
also return `:gone`.

```text
No clause takes this, and it can come back (experimental):
  Depot.show/1, in the `case` at lib/depot.ex:7
    :gone   Depot.fetch/1 returns it at lib/depot.ex:3
```

Check whether `:gone` can reach this call site. Add `--lost-errors` to look for catch-all
clauses that discard an error reason.

To review a branch, try [comparing it with main](comparing-versions.md).

## Write a first contract

[Run this example in Livebook](../notebooks/discount-contract.livemd)

Save this module as `lib/discount.ex`. The contract says a discount must leave the price
between zero and its original value.

<!-- some of these are refuted -->
```elixir
defmodule Discount do
  use Sequent

  @ensures result >= 0 and result <= price
  @spec apply_to(non_neg_integer(), non_neg_integer()) :: integer()
  def apply_to(price, percent), do: price - div(price * percent, 100)
end
```

Inside `@ensures`, `result` is the return value. The compiler leaves the contract out of
the executable code. Run the check in your project directory.

```console
$ mix sequent
```

<!-- report -->
```text
refuted    Discount.apply_to/2 keeps its @ensures             lib/discount.ex:4
    result >= 0 and result <= price
  is false for
    Discount.apply_to(1, 200)
      returned -1
```

Try `Discount.apply_to(1, 200)` in IEx. The function accepts a 200% discount because
the typespec allows any non-negative integer. If callers already restrict discounts to
100%, document that range in the typespec. If the percentage comes from a form or an API,
validate it at the boundary too. A typespec alone won't reject an invalid request.

```elixir
defmodule Discount do
  use Sequent

  @ensures result >= 0 and result <= price
  @spec apply_to(non_neg_integer(), 0..100) :: integer()
  def apply_to(price, percent), do: price - div(price * percent, 100)
end
```

Run `mix sequent --all` to include proved claims in the report.

<!-- report -->
```text
proved     Discount.apply_to/2 keeps its @ensures             lib/discount.ex:4
proved     Discount.apply_to/2 never raises                   lib/discount.ex:6
proved     Discount.apply_to/2 keeps its @spec                lib/discount.ex:6
```

The first line covers every non-negative integer price and every integer percentage
from 0 to 100. The other two lines come from checks that `use Sequent` adds by
default for public functions with a `@spec`.

## What makes this a proof?

You can try all 101 percentages, but the prices have no upper bound. Sequent
uses a symbolic integer to stand for every allowed price. It asks whether the
function can subtract more than the price, or less than zero.

For each solver case used in a proof, cvc5 writes a certificate. Ethos checks it
against the original question. Sequent still has to translate your Elixir correctly
and cover every case. The [proof notebook](../notebooks/inside-a-proof.livemd)
lets you change a bound and see where a proof stops.

## Read the answer

| Answer | Next step |
|:-------|:----------|
| `proved` | Check that the input range and claim match your intent. |
| `refuted` | Replay the call and decide whether the code or contract needs to change. |
| `unknown` | [Find where the proof stopped](when-it-says-unknown.md). |
| `proved_if` | Review the assumptions listed under the claim. |
| `proved_if_returns` | Inspect each place where the call might raise or loop. |
| `aborted` | Resolve the reported problem with the run and try again. |

## Leave it running

```console
$ mix sequent --watch
```

Change the subtraction in `apply_to/2` to addition and save. Watch mode shows the
failing call. Undo the edit and save again to see which verdict changed.

## Run it in CI

```yaml
- run: mix sequent.setup
- run: mix sequent
```

An exit code of 1 means a refutation, 2 means an unresolved claim or a stale acceptance,
and 3 means the check couldn't finish. Use `--allow unknown` or `--allow proved_if` to
permit a specific verdict across the project. To make an exception for one claim,
[list it with a reason](when-it-says-unknown.md#accept-one-claim-in-ci). A refutation still fails the check.

For a reviewed contract, use [`--expect-claims`](reviewing-agent-changes.md#check-the-candidate)
without exceptions. A missing or changed set of claims also gives exit 2.

## Or run it with your tests

To run each claim as an ExUnit test, add a test module.

```elixir
defmodule DiscountTest do
  use ExUnit.Case, async: true
  use Sequent.ExUnit, for: Discount
end
```

A failing test shows what `mix sequent` would show. `mix test --exclude sequent` leaves these tests out. See `Sequent.ExUnit` for more.

## What to use it for

Start with a calculation or a rule that has clear inputs and a costly failure, such as a
spending limit. Database state, message ordering and browser behaviour are outside the model.
In a [study of 192 bug fixes](../docs/research/R.08-where-it-helps.md), a contract could
have caught about 7% of the bugs. About 78% were outside Sequent's scope.

[Write contracts and laws](writing-contracts.md)
