# Comparing two versions

```console
$ mix sequent --against main
```

Sequent compares edited functions with their definitions at the last commit your branch
shared with `main`. Use `--exact` to compare with the named revision itself.

Only compare revisions you trust to compile. Sequent builds the earlier version under
`_build/sequent`, including its macros and configuration. It leaves your working tree and
Git index alone.

## Read the comparison

| Answer | What to check |
|:-------|:--------------|
| `different` | Try the call in the report. Sequent also reports removed public functions and functions made private. |
| `open` | Read the diff. The number of inputs that agreed is test evidence. |
| `same_if` | Review the listed assumptions about other functions and their typespecs. |
| `same` | The results and external calls agree for the inputs covered by the proof, subject to the limits below. |

For example, suppose a refactor changes the empty-list case from returning `[]` to raising
an exception. A single call with `[]` can show that difference. Changing one exception
to another is harder to spot. When both versions fail, Sequent treats the failures as
equivalent. Check callers that rescue a specific exception or catch a thrown value.

Read the input scope in the report. Sequent tries all inputs first, then the inputs
allowed by both typespecs. A proof about a private helper can also be limited to what
its callers observe. For recursive code, `same` assumes both versions finish. A change
that introduces an infinite loop can escape this comparison.

## Where a proof stops

Some changes preserve the result for every input the checker can explore, but need a
different argument for longer lists. You may see a bound in the report.

```text
Proved to be the same as long as no list has more than 4 elements.
```

That covers all elements in lists up to length four. A fifth element could still expose a bug.

An unchanged expression can depend on code you edited elsewhere. For example,
`Enum.sort(offers, Price)` calls `Price.compare/2`. If Sequent needs that comparison to behave
as before and can't establish it, the answer is `same_if`. Protocol dispatch and calls
such as `handler.run(event)` can introduce similar assumptions.

## Use it in review

Treat a changed call as a starting point for a regression test. If the change is intentional,
the example can explain the new behaviour in a pull request.

Expect to review most edits yourself. In the [held-out study](../docs/research/R.17-comparing-versions-held-out.md),
only 2 of 115 edited functions in commits with at most twelve edits were proved `same`.

## In CI

```console
$ mix sequent --against origin/main --allow open --allow same_if
```

This allows unresolved comparisons. A difference still exits with code 1 and a failed
check exits with code 3. Fetch enough history to find the common ancestor. In GitHub
Actions, set `fetch-depth: 0` on the checkout step to fetch the full history.

If `mix.lock` changed, Sequent stops by default. You can compare against the commit just
after the dependency update, or use `--current-packages` to compile both versions with
today's packages. The latter won't show changes inside those packages.
