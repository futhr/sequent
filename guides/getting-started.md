# Getting started

This page takes you from nothing to a first proved contract. It takes about ten minutes.

> #### Checking runs your code {: .warning}
>
> Sequent calls your functions with random arguments, in a second VM. It does so only when it can see that a function does no
> harm: no files, no messages, no database, no call that it cannot follow. Everything else is read and never run.
>
> `--against` also compiles an earlier version of your project. Its macros and its configuration run then, as they do
> whenever you compile that commit.

## Install

You need Elixir 1.18 or later on OTP 27 or later, on macOS or Linux.

> #### Before the first release {: .info}
>
> There is no package on Hex yet. Until then, put this repository next to your project and use `path: "../sequent"` in place of
> the version.

```elixir
def deps do
  [{:sequent, "~> 0.1", only: [:dev, :test], runtime: false}]
end
```

```console
$ mix deps.get
$ mix sequent.setup
```

The second command downloads two programs, about 25 MB together: the solver [cvc5](https://github.com/cvc5/cvc5) and
the proof checker [Ethos](https://github.com/cvc5/ethos). Their versions are fixed, and a file with another digest is never
started. After this, no check needs the network.

## Start with nothing written

Two commands work on any project as it is.

`mix sequent --against main` looks for edited functions that now give another result than before. Try it on any branch.
[Comparing two versions](comparing-versions.md) says how to read the answers.

`mix sequent --sweep lib/some_file.ex` looks at each public function with a `@spec`. Can it raise for arguments that
the `@spec` allows? Does it return what the `@spec` says? Expect to see functions that raise for an empty list or for a
zero. Whether that is a bug is for you to say. Sometimes it is the `@spec` that promises too much.

The sweep also reads every `case` and every `with … else`, with or without a `@spec` around it, and lists what has no clause:

```text
No clause takes this, and it can come back (experimental):
  Depot.show/1, in the `case` at lib/depot.ex:7
    :gone   Depot.fetch/1 returns it at lib/depot.ex:3
```

So `Depot.fetch/1` can return `:gone`, and nobody told `Depot.show/1`. Perhaps you know that it never happens here. If not, this
is the crash that you would have met later. Add `--lost-errors` to also see each `_ ->` that swallows the reason of an error.

## Write a first contract

Take a function that has to be right, such as this discount:

<!-- some of these are refuted -->
```elixir
defmodule Discount do
  use Sequent

  @ensures result >= 0 and result <= price
  @spec apply_to(non_neg_integer(), non_neg_integer()) :: integer()
  def apply_to(price, percent), do: price - div(price * percent, 100)
end
```

`@ensures` is what the function promises, and `result` is what it returned. It is ordinary Elixir. It does not become part of the
compiled module, so it costs nothing when your program runs. Now ask:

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

A discount of 200 percent. This was a real call, made as small as possible, and you can paste it into IEx. Now it is up to you:
is the code wrong, or do you never pass such a number? Here a discount is at most 100 percent, so the `@spec` should say so:

```elixir
defmodule Discount do
  use Sequent

  @ensures result >= 0 and result <= price
  @spec apply_to(non_neg_integer(), 0..100) :: integer()
  def apply_to(price, percent), do: price - div(price * percent, 100)
end
```

`mix sequent` is silent about what is proved. With `--all` you see it:

<!-- report -->
```text
proved     Discount.apply_to/2 keeps its @ensures             lib/discount.ex:4
proved     Discount.apply_to/2 never raises                   lib/discount.ex:6
proved     Discount.apply_to/2 keeps its @spec                lib/discount.ex:6
```

The first line is not the result of many tries. It says that there is no price and no percentage for which this goes wrong. The other two
questions come without being asked, for every public function with a `@spec` in a module that says `use Sequent`.

## Read the answer

| Answer | What it means | What to do |
|--------|---------------|------------|
| `proved` | It holds for every input that is allowed. Not only for those that were tried | Nothing |
| `refuted` | Here is a call for which it really failed | Fix the code, or the contract |
| `unknown` | Sequent could not tell, and says what stood in the way | See [When the answer is unknown](when-it-says-unknown.md) |
| `proved_if` | It holds if the things in the list hold | Read the list |
| `proved_if_returns` | It holds whenever the call returns, but the call may raise or run forever | Read which place that is |

`refuted` always comes from a real call. `unknown` never means that your code is wrong.

## Leave it running

```console
$ mix sequent --watch
```

stays open and checks again each time that you save a file. Break something on purpose, such as `price - div(...)` into `price + div(...)`,
and you see the failing call. Undo it, and the same claim comes back as `proved`. Answers that did not change are only counted, so what you
read is what your last edit did.

## Run it in CI

```yaml
- run: mix sequent.setup
- run: mix sequent
```

The exit code is 0 when all is proved, 1 when something is refuted, 2 when something is not proved, and 3 when the check could
not be done. `--allow unknown` and `--allow proved_if` turn a 2 into a 0. Nothing turns a 1 into a 0.
To let single claims pass, [list them with a reason](when-it-says-unknown.md#leave-it).

Limits are counted in steps and not in seconds. So what passes on your machine passes in CI, with the same versions of Elixir and
Erlang/OTP. Only a machine that is busy far beyond its means can miss an answer. It then says `aborted`, and never something else.

## Or run it with your tests

If your project checks everything with `mix test`, make a test of each claim:

```elixir
defmodule DiscountTest do
  use ExUnit.Case, async: true
  use Sequent.ExUnit, for: Discount
end
```

A failing test shows what `mix sequent` would show. `mix test --exclude sequent` leaves these tests out. See `Sequent.ExUnit` for more.

## What to use it for

It pays off in a few modules: money, permissions, state machines, limits, parsers, merging and ordering. It does not help with
what happens between processes, in a database or in a browser. In a survey of 192 real bug fixes, a contract could have caught about 7 in
100. If those are the ones that wake you up at night, that is a good trade.

Next: [Writing contracts and laws](writing-contracts.md).
