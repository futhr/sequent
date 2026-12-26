# Comparing two versions

```console
$ mix sequent --against main
```

This compares every function that you edited with how it was in the last commit that your branch and `main` have in common. You write
nothing for it. The old version is the contract.

## What the words mean

| Answer | What it means |
|--------|---------------|
| `same` | For every input, both versions return the same, and ask the outside world for the same things in the same order. This is proved |
| `same_if` | The same, if the functions in the list still behave as before |
| `different` | Here is a call for which the two really gave different answers |
| `open` | It could not tell. Read this one yourself |

Two things are left out of `same`. One version may run forever where the other one returns. And when both fail for an input, they count
as the same, whatever error they raise or value they throw. So `raise ArgumentError` that became `raise MyApp.InvalidError` is `same`. If somebody rescues
one of them by name, look at that yourself.

## What it is good for

It finds differences. If an edit changed what a function returns for an empty list, or made it raise for one, you see the call and both
results. That works for every function that can be run, whether or not anything can be proved about it. For an `open` function it still
says how many inputs gave the same result in both versions.

Do not use it to approve a refactoring. In commits of ordinary size it proves few functions `same`. On public libraries it was 22 of
141 where we had tuned it, and 4 of 115 where we had not. The
[research note](../docs/research/R.17-comparing-versions-held-out.md) has all numbers.

What it proves are small steps: a renamed variable, clauses in another order where that makes no difference, a `case` that became a `with`,
a helper that was pulled out or put back, a condition turned around. Most rewrites of list code belong to them too: `Enum.map/2` that became a
comprehension, `Enum.filter/2` and `length/1` that became `Enum.count/2`, a loop of your own that became a call of `Enum`.

It gives up when functions in the middle pass on something new, such as a tuple with three parts where there were two. It also gives up on
loops that collect their result in an argument. For those you may see a line like this:

```text
Proved to be the same as long as no list has more than 4 elements.
```

That covers every possible element, so it is worth more than any number of test runs. A mistake that needs a fifth element is still possible.

## Calls that do not say where they go

`Enum.sort(offers, Price)` calls `Price.compare/2`. If you changed that function too, the answer for the one that sorts is
`same_if`, with the line *if Price.compare/2 behaves as before*. The same goes for `"#{user}"` when you changed how a user is written, and for
`handler.run(event)` when you changed a `run/1`. You see this only if the other function is not `same` itself.

## A different answer is not always a bug

You may have meant it. Then the call that it shows is a good line for the pull request: this is what changes. Often it is an input
that you did not think of, such as `nil`, an empty list or a float where you had integers in mind. If such an input can never
arrive, say so in the `@spec`. When both versions have one, only inputs that both allow are compared.

## In CI

```console
$ mix sequent --against origin/main --allow open --allow same_if
```

This fails only for `different`. It fits pull requests that should not change behaviour. For others it is a report, so let it
print without failing the build.

A shallow clone has no commit in common with the other branch. With GitHub Actions, `fetch-depth: 0` gets the whole history.

If `mix.lock` changed, the comparison stops, because the old version would run with other packages than it was written for. Update
packages in a commit of their own, or add `--current-packages` to compare both versions with the packages of today.
