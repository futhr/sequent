---
sequent:
  id: "SQ.11"
  title: "Statistical estimates"
  domain: assistance
  status: accepted
  priority: low
  created: "2026-12-25"
  updated: "2026-12-28"
  tags: ["statistics", "llm-systems", "after-0.1"]
  depends_on: ["SQ.01", "R.05", "R.22"]
---

# SQ.11 - Statistical estimates

## Overview

The offline interfaces below ship with the core library. The remaining milestone is planned.

An agent can have a provable authorization rule and an uncertain error rate.
Repeated runs can support a claim such as "fails in fewer than 1% of runs, at 95% confidence". That
is another kind of evidence, and it has its own verdict. It starts after 0.1, in the same
separate package as SQ.10.

## The verdict

`estimated` is `met`, `missed` or `undecided`. It always prints the target, the confidence, runs,
failures, the input distribution, the fingerprint of the system and the date.

- **SQ11-R1** An estimate never becomes `proved`, and never supports a proof.
- **SQ11-R2** One failure does not refute an estimate. It does refute a claim of "always".

## Rules fixed before the first run

- **SQ11-R3** These are written down first: target, confidence, input generator, what counts as one run,
  and what a lost run means.
- **SQ11-R4** One run uses one fresh, independent input. Repeating a prompt adds nothing.
- **SQ11-R5** A lost run is a failure by default.
- **SQ11-R6** Split the family error level equally across the claims,
  including repeat attempts. For a plan that can conclude in either
  direction, split each share equally again. Register the number of claims
  and directions before sampling. A one-sided plan can only report
  `met` or `undecided`.

## The rule for stopping

The default may be checked after every run without raising the error rate. With `n` runs and `k`
failures, target rate `0 < p < 1` and error share `a` for one direction, use

```text
E = sum over j of  w[j] * r[j]^k * ((1 - r[j]*p) / (1 - p))^(n - k)
r = 1/10, 1/4, 1/2      w = 1/2, 1/4, 1/4
met when E >= 1/a
```

- **SQ11-R7** It is computed with whole numbers, so every machine gives the same answer.
- **SQ11-R8** For `missed` use the same weights and likelihood ratios
  with alternative rates `q = p / (p + r * (1 - p))`. The two factors
  become `q / p` and `(1 - q) / (1 - p)`. Stop at the first crossing.
  Return `undecided` if neither direction crosses or if the sample
  violates the plan.
- **SQ11-R9** For a fixed plan, compare the exact binomial lower or upper
  tail under `p` with that direction’s share once, at the registered
  sample size. An earlier look gives no verdict.

For a single one-sided claim at 95%, the sequential rule needs 36 clean
runs for “under 10%”, 371 for “under 1%” and 3,724 for “under 0.1%”.
Allowing either conclusion increases those counts to 43, 453 and 4,547.
These are first crossings on an error-free sequence, not sample sizes
that guarantee a decision.

This rule was built for this project from standard results, and nobody has reviewed it. A
statistician reviews it before any release. That is part of the exit test of M9.

## Ledger

- **SQ11-R10** Every run is appended to a ledger. Runs are never removed.
- **SQ11-R11** A changed fingerprint (model, prompt, tools, settings, retry rule) starts a new claim.
- **SQ11-R12** Every estimate has an end date. After it the result is `undecided`.
- **SQ11-R13** Earlier attempts at the same claim are shown.
- **SQ11-R14** For a decision model, fix the label mapping, threshold, treatment of
  abstentions and source of correct labels before sampling. Count one decision per
  independent request, including its retries. Report false approvals, false refusals,
  abstentions and lost requests separately. Changing the mapping, threshold or source
  population starts a new claim.

## Labelled sample summaries

- **SQ11-R15** `Sequent.Estimator` counts observed outcomes for a fixed
  model revision, policy revision and labelled dataset. Require one final
  outcome per distinct request. Reject missing IDs, duplicate IDs, mixed
  series and invalid labels. Keep false approvals, false refusals,
  abstentions and lost requests separate, including the totals for both
  reference classes. Include unavailable results in the conservative
  failure count. Return no proof verdict or confidence guarantee.

## Testing strategy

| Test | Verifies | Where | Covers |
|------|----------|-------|--------|
| SQ11-T1 | An estimate that is `met` never appears among the assumptions of a proof | not built, M9 | R1 R2 |
| SQ11-T2 | A plan with a missing field, a repeated input and a lost run | not built, M9 | R3 R4 R5 |
| SQ11-T3 | Simulated systems at the target rate pass in fewer than 5% of trials, checked after every run, also with several claims | not built, M9 | R6 R7 R8 |
| SQ11-T4 | The numbers above, for both plans | not built, M9 | R7 R9 |
| SQ11-T5 | A removed or edited ledger entry is detected; an old fingerprint, an ended estimate and an earlier attempt | not built, M9 | R10 R11 R12 R13 |
| SQ11-T6 | Replay a labelled sample with retries, abstentions and lost requests. Change one threshold and require a new claim | not built, M9 | R14 |
| SQ11-T7 | Check exact counts on a labelled sample. Reject a retried ID, a changed policy and an empty sample. | `providers_test.exs` | R15 |
| SQ11-T8 | Count first crossings exactly over 200 looks. Unsplit directions and early fixed tests exceed 5%. Check both clean-run thresholds. | `stopping_test.exs` | R6 R7 R8 R9 |

## Sources

- [R.28](../research/R.28-two-directions.md)
- [R.05](../research/R.05-llm-assistance-and-statistics.md)
- [R.22](../research/R.22-verification-for-elixir-agents.md#where-jev-fits)
