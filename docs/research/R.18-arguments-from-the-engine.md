---
sequent:
  id: "R.18"
  topic: "Arguments from the engine"
  category: research
  status: complete
  created: "2026-12-26"
  updated: "2026-12-26"
  decision: adopted
  tags: ["search", "counterexamples", "measurement"]
---

# R.18 - Arguments from the engine

## Summary

When a claim stays open, the solver often knows with which arguments it could fail. Running the code with them costs a few milliseconds.
It finds failures that random input misses, **11 more of 13** in our samples. In well tested code it finds little: **4** in 1,345 claims
about the standard library, and none in 247 edited functions. It is adopted, because a run decides and so nothing can go wrong.

## The question

A random input finds most mistakes, but not this one:

```elixir
def fee({amount, limit}) when amount == 2 * limit + 4321, do: raise("rare")
```

The claim "never raises" stayed `unknown` here, with the remark that 400 inputs passed and that the code is understood completely. The
solver knows better: it has a value for each variable with which the claim fails. Is it worth asking for them, and can they be
trusted?

## What was built

When a claim stays open, the solver is asked for values. They are turned into values of Elixir, checked against the `@spec`, and
the real code is run with them. Only a run that fails counts. The solver knows less than the VM: a function that it
has not read can return anything there.

## What we saw

| Set | Claims | Before | Now |
|-----|-------:|--------|-----|
| Our rare failures: conditions on numbers, tuples, maps, structs, lists, trees, texts | 13 | 2 found | 13 found |
| Our rare differences between two versions | 4 | 2 found | 4 found |
| 30 modules of Elixir's standard library | 1,345 | 267 `refuted`, 494 `unknown` | 271 `refuted`, 490 `unknown` |
| 247 edited functions from the tuning set of [R.14](R.14-comparing-versions-on-public-history.md) | 247 | 48 `different`, 127 `open` | no change |

Where random input had already won, the number stood in the code, and such numbers are always tried. It fails as soon as two values have to
fit each other.

A question for values takes 3 ms in the median. The sweep of the standard library took 56 seconds instead of 64, which is within what
two runs differ by.

The four new ones in the standard library are real by the letter of the `@spec`. For example, `NaiveDateTime.new/2` raises for a date
and a time from two calendars, and `Macro.decompose_call/1` can return `{true, [], false}`, although the last part should be a list.

So it is what it looks like: a net for rare cases. It finds mistakes that somebody planted, and little in code that is well tested. In
commits that say "refactor", the differences are of the common kind, and random input has already found them. We keep it because it costs
almost nothing, and because a rare case is just what nobody thinks of when writing tests.

## Mistakes on the way

1. **Arguments that did not fit.** At first, a type that is only understood in part let every value through. `Path.basename(0)`
   was then `refuted`, although `0` is no path. There were eleven of these. Now arguments that do not certainly
   fit are not run, whoever made them.
2. **A map that contains itself.** For the solver this is an ordinary value. Turning it into a map of Elixir never came to an end.
3. **An empty map that was not empty.** A proof never needs to know that the map without keys has no keys, so we had not said so. The
   proofs were right, and the values made no sense.
4. **Too much repair.** A tree with one wrong leaf was replaced by an empty tree, because that is one change. Now a change costs as much
   as the part that is given up.

## Where it ends

- A text is known by its length and by the parts that it was joined from. The bytes inside a pattern such as `<<7, n::16, _::binary>>` are
  not known, and neither is what `String.split/2` makes of it.
- The result of a function that was not read is made up. Then the run does not fail, and the claim stays open.
- A function value is replaced by a made one that fits its type.

## Sources

- [SQ.05](../specs/SQ.05-proof-search.md), R7, R22 and R23
- [SQ.13](../specs/SQ.13-same-behaviour.md), R21
- `test/support/rare.ex` and the last four edits in `test/support/edits.ex`
