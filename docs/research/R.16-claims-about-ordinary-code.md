---
sequent:
  id: "R.16"
  topic: "Claims about ordinary code"
  category: research
  status: complete
  created: "2026-12-26"
  updated: "2026-12-26"
  decision: adopted
  tags: ["claims", "benchmarks", "percentages", "maps"]
---

# R.16 - Claims about ordinary code

## Summary

The public induction problems are about loops over lists and trees. Applications are about money, permissions and
maps. So 32 claims were written about code of that kind, each with a false twin. At first 25 were proved. The other
seven had six ordinary causes, none of which the public problems had shown. Now all 32 are proved, and no twin is.

## The set

It lies in `test/support/claims/` and has three modules:

| Module | About | Claims |
|--------|-------|-------:|
| `Money` | Splitting a bill, discounts, fees, a ledger, transfers | 8 |
| `Access` | Roles, sign-off by several people, a document that goes through states | 11 |
| `Data` | Ranges, pages, a limit on requests, input from outside, options, a cart | 13 |

A twin is the same claim with a mistake that people make: a condition that was left out, `<` for `<=`, or a rule that forgets
one role. Each is refuted by running it. With the runs switched off, none is proved.

## What stood in the way

**Useless smaller cases took the place of the useful one.** A proof by induction gets at most eight smaller cases.
For a document with four states, most of the eight changed the state and left the list of events as it was. Nothing got
smaller, so they were of no use, and the one that was needed came ninth. Those that take a list or a tree apart now come first.

**The search for facts did not know the library.** It built equations from the functions of the project only. But a claim
such as "a further vote never takes approval away" is about `votes ++ more`. Now `++`, `length/1`, `Enum.sum/1`,
`Enum.count/1`, `Enum.concat/2` and `Enum.reverse/1` take part.

**Random numbers are never the same.** A function counted votes and left out those of the author. In all runs the author had
not voted, so it looked as if the author did not matter. That equation pushed out the right one, which was a special case of
it. Two things changed. An equation has to pass all runs before it can push out another one. And a quarter of all inputs now have only
the numbers 0 to 3, so that they meet. That also refuted a false claim about ranges that touch, which 400 inputs had passed before.

**`options[:order]` cost 1,510 steps to read, and `Keyword.get(options, :order)` cost 26.** `Access.get/3` was taken for a function that calls
itself, because its error message prints the key, and printing can reach `Access` again. Functions that use it were over the limit and
stayed unread. It has a model, which is now used first. That costs 10 steps.

**What was obvious was never said.** For a variable with the type `%{left: integer()}`, Sequent knew that it is a map, so it never
asked and never said so. When the same value came back as a part of a tuple, the solver did not know it. The same was true of
tuples.

**Percentages.** For `price - div(price * percent, 100)`, the solver has to see that `price * percent` is at most
`price * 100`. It proves that alone, and gives up when it stands inside of the division. One plain statement about each two
products with a common factor is enough. It holds for all integers, and a test lets the solver prove it.

## Effect on the public problems

| Set | Before | After |
|------|-----:|-----:|
| `isaplanner`, of 86 | 75 | 76 |
| `prod`, of 74 | 62 | 62 |

One proof was lost and two were won. No false problem was proved.

## Limits

The prover was improved until these claims were proved. So they say what works, and not what to expect. That needs claims by
someone who has not seen the prover, which [SQ.12](../specs/SQ.12-benchmarks-and-conformance.md) plans as its set of new laws. All 32 are also short.

What the exercise did show is where to look: half of the causes were in how code is read and in what is said about it, and not in the
search for a proof.

## Decision

Adopted. The set runs with every test run, and a claim that gets lost fails it.
