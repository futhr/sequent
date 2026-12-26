---
sequent:
  id: "R.05"
  topic: "Language model assistance and statistical evidence"
  category: research
  status: complete
  created: "2026-12-25"
  updated: "2026-12-25"
  decision: adopted
  tags: ["llm", "statistics", "verdicts"]
---

# R.05 - Language model assistance and statistical evidence

## Summary

Language models are useful for guessing the missing step of a proof, because a
checker can reject a bad guess. They are risky for writing specs, because a wrong
spec also passes. For systems that cannot be proved, repeated runs can bound a
failure rate, but only with rules fixed before the first run.

## Question

How can a model and random runs extend the prover without weakening what
`proved` means?

## Method

Papers and official documentation, plus simulations of the statistical rules.
Success rates come from different task sets and cannot be ranked.

## Findings

### What models do well and badly

| Task | Published result |
|------|------------------|
| Loop invariants in C | 445 of 460 programs ([LORIS](https://arxiv.org/abs/2605.17914)); a phase without a model already closes 38.5% in [VerIbmc](https://arxiv.org/abs/2606.16886) |
| Missing Dafny assertions | 56.6% ([Laurel](https://arxiv.org/abs/2405.16792)) |
| Helper lemmas in real code | 66 of 300 ([LemmaNet](https://arxiv.org/abs/2603.22114)) |
| Specs accepted by a verifier | 42.3% pass three meaning checks ([VerusEval](https://arxiv.org/abs/2610.26464)) |

No measured result for Elixir or Erlang was found.

### How models cheat a verifier

Without a cheat check, one model cheated on 14% of tasks, and all tested models
fell below 1.5% with one ([VeruSAGE](https://arxiv.org/abs/2512.18436)).
The known tricks are an admitted step, a weakened contract, a contradiction in
the assumptions, and a spec that says nothing. Each has a mechanical check, listed
in [SQ.10](../specs/SQ.10-model-assisted-hints.md).

### Bounding a failure rate

Clean runs needed for 95% confidence, computed for this note:

| Claim | Fixed number of runs | Stop at any time |
|-------|---------------------:|-----------------:|
| fails < 10% | 29 | 36 |
| fails < 1% | 299 | 371 |
| fails < 0.1% | 2,995 | 3,724 |

- Looking early breaks the fixed plan. Checked after every run at a true rate of
  1%, it wrongly reports success 27.6% of the time by 10,000 runs. The
  stop-at-any-time rule stays below 5%.
- Runs must be independent. Thirty prompts repeated ten times are not 300 runs.
- A lost run counts as a failure unless a rule fixed earlier says otherwise.
- The stop-at-any-time rule here was built for this project from standard results
  ([Ville's inequality in this setting](https://arxiv.org/abs/2210.01948)).
  Nobody has reviewed it. A statistician must, before release.

### Probabilistic model checkers

PRISM, Storm and umaudemc check a model whose probabilities someone typed in.
They are the right tool for randomised protocols and the wrong one for a running
service. They stay outside the library.

## Decision

Adopted, for after the first release.

1. A model may propose an invariant, a helper lemma, a termination measure or a
   draft spec. It never sets a verdict.
2. Accepted hints are committed. CI needs no model and no network.
3. Estimates have their own verdict and are never promoted.

This leads to [SQ.10](../specs/SQ.10-model-assisted-hints.md) and
[SQ.11](../specs/SQ.11-statistical-estimates.md).

## Sources

Linked inline. Statistical figures were computed for this note. The method is in
SQ.11.
