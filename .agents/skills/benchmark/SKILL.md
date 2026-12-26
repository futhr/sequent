---
name: benchmark
description: Measure Sequent - scores on the fixed sets, share of same on history commits, speed of questions, reading and certificates - and publish or compare the results. Use when a number will be written down or used for a decision.
---

# Measure

Input: the question that the number answers. Output: the number with its set, commit, versions, budgets,
machine and spread.

The sets and their rules are in [SQ.12](../../../docs/specs/SQ.12-benchmarks-and-conformance.md). Do not
change a set to improve a score. Do not look inside the held-out set. The history set is chosen by its
written rule before anything runs.

**Scores.** Run the set twice in new processes. If a verdict differs, that is the finding. Count what did not
load as not proved. Report soundness first: a better score with one false proof is worse.

**Speed.** Use a quiet machine, and say so when it was not. Warm up, then repeat. Give the median, the ninth
decile and the slowest, never the best. Separate reading, evaluating, asking, proving and checking,
because they have different cures. Compare with the last result on the same machine only, and run old and new
in turns.

**Comparisons with real runs.** Report how many calls returned a value. If both versions raise on random
input, nothing was compared.

Before you believe an improvement, check that both runs answered the same questions with the same verdicts.
Faster because it gave up earlier is a common result.

Third-party code is fetched at a fixed commit and stays out of the repository. Keep long runs to a few
parallel lanes, so that the machine stays usable and the times mean something.
