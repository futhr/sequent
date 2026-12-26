---
sequent:
  id: "R.04"
  topic: "Engine choice"
  category: research
  status: complete
  created: "2026-12-25"
  updated: "2026-12-26"
  decision: adopted
  tags: ["cvc5", "z3", "lean", "antt", "certificates"]
---

# R.04 - Engine choice

## Summary

Use **cvc5** to close cases, and have **Ethos** check a proof for each one. In the prototype cvc5 was
slightly weaker than Z3 and half as fast. But each of its 474 closed answers came with a proof
that two independent checkers accepted, so the solver does not have to be trusted. Lean can check
what a solver proof cannot cover, and is too large to require. Z3 stays possible for finding
examples. Rattle's prover is not used.

## Question

Which engine is fast, repeatable and small, and how do we avoid trusting it?

## Method

The same laws, induction search and budgets ran on Z3 5.5.0 and cvc5 1.5.0. Small handwritten laws ran
on Rattle's prover (AnTT) and Lean 4.36.0. Proofs were checked with Ethos 0.3.0 and Pathos `de71476`.
All runs were on one shared Apple silicon machine. The "laws on real code" are those of
[R.01](R.01-feasibility-on-real-code.md), and cannot be repeated from this repository.

## Results

### Strength

| Set | Z3 | cvc5 |
|-----|---:|-----:|
| Laws on real code, of 33 | 24 | 23 |
| True trap laws, of 13 | 13 | 13 |
| False laws proved | 0 | 0 |
| TIP `isaplanner`, of 86 | 61 | 62 |
| TIP `prod`, of 74 | 34 | 31 |

At first cvc5 reached only 46 on `isaplanner`. It does not split a variable into its shapes on its
own. Once the search states the shapes ("this list is empty or has a head"), the gap closed. Doing
that always cost laws on real code, so it is a second attempt and not the default.

### Proofs that can be checked

| Step | Result | Median |
|------|--------|-------:|
| cvc5 writes a proof | 474 of 474 closed answers | 16 ms |
| Pathos accepts it | 474 | 10 ms |
| Ethos accepts it | 474 | 33 ms |

23 of the 474 answers are about termination. They took longer: 40 ms for the proof.

A correct proof of a different problem is worthless, so the proof must also rest on nothing but what
Sequent wrote. In the evaluation, a small script of our own compared every assumption with the
problem. It accepted all proofs and rejected all altered ones. It was then replaced by something
better, because our own code should not be trusted for this.

cvc5 can write a proof without declarations, as a proof about a problem file
(`--proof-print-reference`). Ethos then reads that same file (`--reference`) and accepts an
assumption only if the file states it. On 140 questions from real code
([R.10](R.10-versions-and-rules.md)):

| Input to Ethos | Result |
|----------------|--------|
| Proof and its own problem | 140 accepted |
| The last assertion of the problem replaced by `true` | 140 rejected |
| The goal of the problem changed | 140 rejected |

The median was 36 ms, the slowest 245 ms, with four at a time.

A checker can still be fooled by a proof that brings its own rules. Ethos accepted one that used
`include`. So Sequent scans each proof for the five commands that cvc5 needs, and refuses any other.

cvc5 needs its safe mode to write complete proofs. That mode refuses the `match` syntax and did not
work in a long-lived session. So the search uses a session, and each closed case is proved once more
in a new process.

Z3 has no proof format with a comparable independent checker.

### Speed

Time for a proved law on real code, with random runs: Z3 22 ms, cvc5 45 ms (medians). cvc5 also crashed
or hung on 2 of the 33 laws and on 2 functions. [R.12](R.12-separate-program-or-inside-the-vm.md) uses
that when it decides how to run it.

### Repeatability

In four runs for each case, step counts were equal for both solvers.

One law was `unknown` or proved depending on which laws ran before it. The cause was in the prototype:
random inputs came from one seed for the whole run, and a comparison shared the proof session. After
both were fixed, all 26 laws of that set gave the same verdict and strategy with and without
history.

All 945 cvc5 cases gave the same answer on macOS arm64, Linux arm64 and Linux x86-64 (emulated).
Step counts matched in 944. The other one ran out of budget everywhere, and stopped 12 steps apart.
The text of a proof differs between systems in the order of its parts.

### Size and care

| Engine | Size | State |
|--------|-----:|-------|
| cvc5 1.5.0 | 22.6 MB | Regular releases; macOS and Linux on arm64 and x86-64 |
| Ethos | 0.7 MB, and rules of 0.7 MB | Reference checker for cvc5 proofs, regular releases |
| Pathos | 9.7 MB | Checker proved sound in Lean; six weeks old, one author, no releases |
| Z3 5.5.0 | 34 MB | Regular releases |
| Lean 4 | 3.0 GB; 508 MB at the least | Very active; kernel bugs were reported in 2026, and all found reports were fixed |
| AnTT | 47.7 MB | Not maintained; four proofs of false in its new kernel, all fixed |

### What a solver proof does not cover

1. That every function ends. If one does not, the equations contradict each other.
2. That the cases together make up the induction.
3. That the reading of Elixir is right.

Lean can check the first two, from a file that Sequent writes. The third stays ours.

## Comparison

| Criterion | cvc5 | Z3 | Lean | AnTT |
|-----------|------|----|------|------|
| Finds proofs of our cases | yes | yes | most | failed on a law with signed integers |
| Independent check of each proof | yes, small | no | yes, large | same code only |
| Everyday speed | good | best | good when kept running | poor on macOS |
| Install | small | small | large | small, needs a fork on macOS |

## Decision

Adopted.

1. cvc5 and Ethos are the only required programs.
2. `proved` needs a checked proof for every case.
3. Pathos was a second opinion in the evaluation and is not used further.
4. Lean waits until M7.
5. All engine code is in one place, so that Z3 can be added when it earns it.

Look at this again when verdicts differ between platforms, when a soundness bug appears in cvc5's
rules for functions, data types or linear integers, or when the search spends most of its time in
cvc5.

## Sources

- [cvc5 proofs](https://cvc5.github.io/docs/latest/proofs/output_cpc.html),
  [cvc5 resource limits](https://cvc5.github.io/docs/latest/resource-limits.html)
- [Ethos](https://github.com/cvc5/ethos), [Pathos](https://github.com/daniel-larraz/pathos)
- [Lean: validating proofs](https://lean-lang.org/doc/reference/latest/ValidatingProofs/)
- [Rattle](https://github.com/anthropics/rattle), `antt/docs/soundness-record.md`
