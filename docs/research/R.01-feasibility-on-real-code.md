---
sequent:
  id: "R.01"
  topic: "Feasibility on real Elixir code"
  category: research
  status: complete
  created: "2026-12-25"
  updated: "2026-12-26"
  decision: adopted
  tags: ["prototype", "benchmark", "soundness"]
---

# R.01 - Feasibility on real Elixir code

## Summary

A throwaway prototype read compiled Elixir, translated it, and proved laws about it with no
handwritten proof. It proved **24 of 33 laws** about functions from five Elixir libraries, at a
median of 12 ms for each law. It gave the same answers on every run. The translation agreed with the
real VM in all 60 comparisons.

Two other results matter more than that score.

**The prototype was unsound, twice.** Our own traps found the first holes. Then reviewers wrote 223
false laws, and it "proved" 120 of them. Strict rules closed all known holes and cost no true law.
[R.07](R.07-attack-on-the-prototype.md) has the causes, and the specs now forbid each one.

**It was not a strong prover.** On a published benchmark that was not used for tuning, it proved 44 of
326 problems. The best published result without helper lemmas is 113.

The decision was to build it, for pure code, in gated steps.

## Question

Can ordinary Elixir functions, unmodified, be checked against laws automatically, in milliseconds,
with the same answer every time?

## Method

1. Read the compiled form and the `@spec` of a function from its BEAM file.
2. Translate both into a typed form that keeps clause order.
3. Run up to 400 random inputs on the real function. A failing input ends the search.
4. Compare the translation with the VM on up to 60 of those inputs.
5. Try a fixed list of inductions, and let Z3 close each case with a counted budget.

The functions and laws were picked by hand, leaning towards code with rules worth stating. So 24 of
33 is not an estimate for all Elixir code. The functions belong to other projects, and their code
is not part of this repository. These results therefore cannot be repeated from here.
[SQ.12](../specs/SQ.12-benchmarks-and-conformance.md) defines the sets that can.

The machine was Apple silicon with 18 cores, shared with other work. Elixir 1.20.4, OTP 29, Z3
5.5.0, Lean 4.36.0.

## Results

### Real code

| Check | Result |
|-------|--------|
| Laws proved, no handwritten proof | 24 of 33 |
| Functions shown never to raise on inputs their `@spec` allows | 28 of 33 |
| Functions shown to return what their `@spec` says | 27 of 33 |
| Translation equals the VM | 60 comparisons of up to 60 calls each, 0 differences. Calls that raised were left out |
| Planted bugs caught | 7 of 8 |

The two function checks need nothing written. They come from the `@spec`.

The missed bug changed `<` to `<=` in a function that rejects unsorted lists. No law said "no
duplicates", so every law stayed true. The proofs were right and the laws were weak. That is why
[SQ.06](../specs/SQ.06-soundness-gates-and-trust.md) plans a report of changes that no claim
notices.

### What stayed unknown

| Missing technique | Laws |
|-------------------|-----:|
| Generalising a constant or a running total | 3 |
| A termination argument for a function that trims from the end | 1 |
| A fact about a fold over a list | 1 |
| Reasoning about slices of a binary | 1 |
| Integers of several bytes | 1 |
| Tagged tuples in a list, and a proof that a callee returns | 2 |

### Coverage

The laws above are about chosen functions. In three whole libraries, only 52 of 275 functions with a
`@spec` that looked pure could be translated, or 19%. The most common obstacle was a type written as
plain `map()`. This led to another way of reading, [R.09](R.09-open-world-reading.md).

### Soundness

| Trap | Before | After |
|------|--------|-------|
| 3 laws about functions that loop forever | 2 "proved" | 0 |
| 27 false laws about awkward Elixir behaviour, without random runs | 5 "proved", 1 waved through | 0 |
| 13 true versions of those laws | 13 proved | 13 proved |

An equation such as `f(n) = f(n) + 1` proves anything. Refusing the equation was not enough, because
the induction taken from the same function was just as wrong. Both must be refused.

`_ = div(1, a); true` raises for `a = 0`. A law must return as well as be true, and values that
nobody uses still count.

Random runs alone refuted 24 of the 27 false laws. They would have hidden the holes, so the
prover must also be tested without them.

### A second opinion

Each proof was exported to Lean and rebuilt there. Lean confirmed 20 of the 24 laws and 12 of the 13
true traps, with only its three standard axioms, at about 0.8 s for each file. Later work brought this to
34 of 39. The rest are not known to be wrong: Lean's automation gave up on most of them.

### Speed

Warm process, 24 proved laws, random runs not included:

| Step | Median | Slowest |
|------|-------:|--------:|
| Translate | 0.1 ms | 2.5 ms |
| Define functions and find facts | 5.6 ms | 77.0 ms |
| Prove | 3.6 ms | 21.6 ms |
| **Total** | **11.9 ms** | **80.9 ms** |

All 24 took 0.54 s one after another, on Z3. [R.04](R.04-engine-choice.md) has cvc5. Large budgets did
not help. Failures cost seconds and gained almost nothing, so small budgets are the default.

### Repeatability

Five runs of 33 laws in one process gave the same answer and the same strategy each time. Two
separate runs of everything gave the same verdicts. Two runs of the TIP benchmark proved exactly
the same problems.

### Published benchmark

[TIP](https://github.com/tip-org/benchmarks), commit `bace5b2`, BSD-3-Clause. The published figures are
from [IJCAR 2024](https://www.cse.chalmers.se/~slrn/papers/LDSAI_IJCAR_2024.pdf) and
[VMCAI 2015](https://lara.epfl.ch/~kuncak/papers/ReynoldsKuncak15InductionSMTSolvers.pdf).

| Set | Use | Proved here | Published, without lemmas |
|-----|-----|------------:|---------------------------|
| `isaplanner` | tuning | 61 of 86 | 41 to 76 of 85 |
| `prod`, theorems | tuning | 15 of 50 | 7 to 27 of 50 |
| `tip2015` | held out | 44 of 326 | 39 to 113 of 326 |
| `false` | must stay 0 | 0 of 68 | not applicable |

The median time for a proof was 15 to 39 ms. Published tools had 30 to 300 seconds.

Of the 326 held-out problems, 98 use features that the loader refused, 35 failed in the loader and 2
gave no result. In the `false` set 45 loaded, so "0 proved" rests on those 45.

## Decision

Adopted, for pure functions with a `@spec`. Speed and repeatability were shown. Coverage and the
strength of the prover were the open risks. Coverage was answered by R.09.

The prototype is not a base to build on. The traps, the attack laws and the TIP lists become
permanent tests.
