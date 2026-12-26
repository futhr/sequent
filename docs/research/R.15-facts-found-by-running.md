---
sequent:
  id: "R.15"
  topic: "Facts found by running the code"
  category: research
  status: complete
  created: "2026-12-26"
  updated: "2026-12-26"
  decision: adopted
  tags: ["induction", "facts", "benchmarks"]
---

# R.15 - Facts found by running the code

## Summary

Many claims about loops need a second fact that nobody wrote down. That `rev(rev(xs))` is `xs` rests on how
`rev` treats `xs ++ [x]`. This note tried to find such facts by running the functions, and to prove each before
it is used. On two public sets of induction problems the number of proofs rose from 65 to 75 of 86 and from 26
to 62 of 74. No false problem was proved. Adopted.

## Question

Can the prover find the missing step on its own, without a person who names it and without any risk that a wrong
one slips in?

## Prior art

The idea is known as *theory exploration*. QuickSpec finds equations between Haskell functions by testing.
Hipster gives them to a proof assistant and keeps those that it can prove. [R.02](R.02-prior-art-in-automatic-induction.md)
lists both. What is new here is only the setting: values without static types, a claim that decides which functions are looked at, and
an engine that is never given a sentence about all values.

## Method

1. Take up to five recursive functions that the claim is about, directly or through others.
2. Build small expressions from them, from variables and from the shapes of their types. The smallest come
   first. Run each with 40 fixed random inputs.
3. Two expressions with the same results give an equation. Try it with 200 further inputs.
4. Prove each equation like any law, with those that were proved before it. Drop the rest.
5. Try the claim again after every few new facts.

A fact is not given to the engine for all values, because it would then search without end. It is said only for
values for which one of its sides already stands in the question.

The sets are `isaplanner` and `prod` from the [TIP benchmarks](https://github.com/tip-org/benchmarks), written as Elixir
modules by a script. They are the tuning sets of [SQ.12](../specs/SQ.12-benchmarks-and-conformance.md).

## Results

| Step | `isaplanner`, of 86 | `prod`, of 74 |
|------|-----:|-----:|
| Typed prototype, for comparison | 62 | 31 |
| Induction on open values, no facts | 65 | 26 |
| Facts, and following one function at a time | 75 | 58 |
| `@spec`s read for the types at hand | 75 | 60 |
| Small groups of functions first, nothing thrown away too early | 75 | 62 |

False problems proved: 0 of 67 (set `false`, also when nothing is run first, so that only the reasoning stands
in the way). The set has 68 problems, but one of them is true as it is written.
[SQ.12](../specs/SQ.12-benchmarks-and-conformance.md) says why.

The held-out set `tip2015` was run once, when the work was done and nothing was changed for it afterwards:

| `tip2015`, of 326 | Before | With facts |
|------|-----:|-----:|
| Proved | 50 | 61 |
| Proved, if a named assumption holds | not counted | 8 |
| Refuted | not run | 5 |

The gain is much smaller than in the tuning sets. 126 of these problems are about sorting, where a fact needs a condition.
Six of those are proved with an assumption, and none without. Another part is about arithmetic with numbers that are built
from `zero` and `succ`. So the numbers of the tuning sets say
what the method can do, and this one says what to expect from claims that nobody had in mind.

The five refuted problems should be true, so each was calculated again by a separate program. The inputs that were found
do break them. All five are about `mul3acc`, which adds up `x y z` in the place where its twin `mul3` adds up `x2 x3 x4`. With
that sum it is a product, as its comment says. As published it is not: `mul3acc 1 3 1` is 6. That is a slip in the
benchmark, and the problems are `weird_nat_mul3_same`, `weird_nat_mul3acc_spec` and `weird_nat_mul3acc_assoc1` to `3`.

## What made the difference

**Few statements beat many.** With more facts at hand, proofs got lost. `length(xs ++ ys) == length(ys ++ xs)` was
proved while one fact was known, and stayed open once `++` was also known to be associative: the additional
statements used up the limit. So each equation is first tried without any facts, and each fact gets the same small share of
what is said.

**An equation that follows from another one is not useless.** The first version left out whatever followed from
an equation found earlier. But that one was not proved yet, and often what was left out was the step that its proof
needed. Now only what follows from *proved* facts is dropped.

**Groups matter.** With five functions the number of expressions runs out before the useful ones are built.
Each function is now looked at with those that it calls, before all of them together.

**A low limit for facts.** A question about a fact gets 50,000 counted steps, a quarter of what a claim gets, and only
one level of induction. This cost no proof and saved a third of the time. With 20,000 steps, eleven proofs of `prod` were lost.

## What it costs

A claim that needs no facts pays nothing. One that does mostly takes under 10 seconds with all workers busy, and the
slowest one took 38. The search stops after 600 questions. An open claim costs the most, because the whole search
is in vain. The answers are therefore worth keeping ([SQ.08](../specs/SQ.08-incremental-checking-and-receipts.md)).

## What does not work

- **Facts with a condition.** `insert(x, xs)` is sorted *if* `xs` is. Only equations are looked for, so claims about sorting stay
  open. A developer can write that step as a law and name it with `uses:`, and then the claim is proved.
- **Two calls that split the same tree.** `flat(mirror(t)) == rev(flat(t))` stays open, although all facts for it are found and
  proved. The question shows each case of `flat(left)` on its own, and nothing is said about the call as a whole. A first repair
  was tried, gained nothing and lost four other proofs.
- **Functions as arguments.** Functions of the standard library took no part either. Those that do not take a function were
  added later ([R.16](R.16-claims-about-ordinary-code.md)).

## Limits

The two sets were used for tuning. Their problems are small, and all of their data is of types that contain
themselves. Real contracts are about numbers and maps more often. These scores say how good the search is at loops, and not how
often a contract from an application is proved. [R.16](R.16-claims-about-ordinary-code.md) looks at that.

## Decision

Adopted, as SQ05-R16 and SQ05-R17. The search never makes a claim true. All it can do wrong is cost time.
