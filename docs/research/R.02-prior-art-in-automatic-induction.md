---
sequent:
  id: "R.02"
  topic: "Prior art in automatic induction"
  category: research
  status: complete
  created: "2026-12-25"
  updated: "2026-12-25"
  decision: adopted
  tags: ["induction", "determinism", "usability"]
---

# R.02 - Prior art in automatic induction

## Summary

Tools for Scala, Haskell, Rust, Lisp and Dafny have tried most of what Sequent
needs. Three of their lessons decide the design: take the induction from the
function's own recursion, count steps instead of seconds, and say why an answer is
unknown. We found no Elixir package that proves contracts automatically.

## Question

Which techniques bring the most proofs per unit of effort, and which mistakes
have other tools already paid for?

## Method

Papers, manuals and source repositories, read directly. Items seen only in a
search index are marked `[search]`. No other tool was run for this note.

## Findings

### Induction

- Removing recursion-shaped induction from Vampire dropped it from 259 to 200 of
  327 problems, the largest loss of any feature tested ([paper](https://repositum.tuwien.at/bitstream/20.500.12708/18621/1/Hajdu-2021-Induction%20with%20Recursive%20Definitions%20in%20Superposition-vor.pdf)).
- One guess is not enough. Hand-written heuristics picked the human's induction
  first time in 38% of cases, and within ten tries in 73% ([paper](https://arxiv.org/pdf/2009.09215.pdf)).
- Without helper lemmas, tools reach 68 to 76 of 85 easy problems but only 7 to
  27 of 50 hard ones ([VMCAI 2015](https://lara.epfl.ch/~kuncak/papers/ReynoldsKuncak15InductionSMTSolvers.pdf),
  [IJCAR 2024](https://www.cse.chalmers.se/~slrn/papers/LDSAI_IJCAR_2024.pdf)).
- Guessed lemmas must be tested before use. With that filter off, CVC4 kept 1 of
  37 gains (VMCAI 2015).
- ACL2, which is untyped like Elixir, lost seven benchmark problems when type
  facts were not supplied ([paper](https://web.archive.org/web/2016id_/http://pubs.doc.ic.ac.uk/zenoTwo/zenoTwo.pdf)).
  `@spec` must therefore become a hypothesis.

### Repeatability

- 2.6% of 17,043 solver queries flipped under harmless edits, and up to 5% in one
  project ([Mariposa](https://repositum.tuwien.at/bitstream/20.500.12708/188825/1/Zhou-2023-Mariposa%20Measuring%20SMT%20Instability%20in%20Automated%20Program%20Verific...-vor.pdf)).
- 78% of observed instability came from irrelevant context ([paper](https://par.nsf.gov/servlets/purl/10641864)).
- Dafny, SPARK and Lean all count resources instead of time
  ([Dafny](https://dafny.org/latest/VerificationOptimization/VerificationOptimization),
  [SPARK](https://docs.adacore.com/spark2014-docs/html/ug/en/source/how_to_run_gnatprove.html),
  [Lean](https://lean-lang.org/doc/reference/latest/IO/Timing/)).
- Counts are only comparable for one exact solver build, so versions are pinned.

### People

- The first question of experienced Dafny users is whether the code is wrong or
  the prover is stuck ([study](https://cseweb.ucsd.edu/~mcoblenz/assets/pdf/OOPSLA_2025_Dafny.pdf)).
- New Liquid Haskell users lost most time to unclear messages, internal names and
  wrong highlights ([study](https://catarinagamboa.github.io/papers/pre_print_barriers_liquid_types.pdf)).
- Practitioners name ten seconds as the point of annoyance ([study](https://arxiv.org/pdf/2510.20514v2)).
- Weak specs are common. Mutating the code found about one weak contract per 241
  lines of verified Dafny ([MutDafny](https://arxiv.org/pdf/2511.15403)).

## Comparative Analysis

| Tool | Proof effort | Induction | Counterexamples | Lesson for Sequent |
|------|--------------|-----------|-----------------|-------------------|
| ACL2s | Hints | Automatic, from recursion | Yes, by testing | Closest in spirit; test first |
| Dafny | Lemmas | Automatic, since narrowed | Limited | Eager automation costs stability |
| Stainless | Annotations | By request | Yes | Unfolding alone does not finish |
| Liquid Haskell | Refinement types, proofs | By hand | Weak | Messages decide adoption |
| Verus | Proof functions | By hand | Limited | Prefer fast solver queries |
| Lynx | Lean proofs | By hand | No | See [R.06](R.06-why-a-new-library.md) |

## Decision

Adopted. The rules below bind the specs named.

| Rule | Spec |
|------|------|
| Induct on the function's own recursion first, then on lists | SQ.05 |
| Try a short, fixed, ordered list | SQ.05 |
| Budgets are counted, and a time limit yields `aborted`, never `unknown` | SQ.05, SQ.07 |
| Send only reachable definitions, in one fixed order | SQ.04 |
| Refute on the real VM before proving | SQ.05 |
| `unknown` names its kind and the failing case | SQ.09 |
| An empty precondition is an error | SQ.06 |
| Tune on `isaplanner` and `prod`, hold out `tip2015` | SQ.12 |

After the base prover, the first additions are laws that use other laws, and then running
totals.

## Sources

Linked inline. Items not opened directly: the Why3 replay report and the
accumulator paper `[search]`.
