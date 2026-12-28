---
sequent:
  id: "R.28"
  topic: "What happens when an estimate can go either way?"
  category: research
  status: complete
  created: "2026-12-28"
  updated: "2026-12-28"
  decision: adopted
  tags: ["statistics", "estimates"]
---

# R.28 - What happens when an estimate can go either way?

Giving each direction a 5% allowance led to a wrong conclusion on
7.12% of the probability mass in a small experiment. Splitting the
allowance between the two directions cut that to 3.52%. This affects
the proposed statistical rule. The library only counts observations.

## Question

A team asks whether fewer than one in ten independent requests fails.
If the rate is exactly 10%, neither “below” nor “above” is true. How
often would a procedure report one of them by the 200th request?

## Method

Run `mix test --seed 0 test/sequent/stopping_test.exs`. The test uses
integer arithmetic. At row zero one path is live. Each live path
contributes nine units to the same failure count in the next row and
one unit to the next higher count. A path stops contributing as soon
as the procedure reports a conclusion. At row 200 the missing mass
divided by `10^200` gives the probability of having stopped.

For the fixed plan we used the exact lower binomial tail. For the
sequential plans we used the likelihood ratios in
[SQ.11](../specs/SQ.11-statistical-estimates.md#the-rule-for-stopping).
The control that repeats the fixed test uses the full binomial
distribution at each look, even after some paths have stopped.

## Results

The test uses whole parts per million. Both runs, on Elixir
1.18.4 with OTP 27 and 1.20.4 with OTP 29, gave the same integers.
A second calculation counted surviving histories without weights and
applied rational probabilities at the end. All six values agreed.

| Plan | Threshold for each direction | Wrong conclusions per million |
|---|---:|---:|
| Fixed plan, one look at 200 | Tail at most 1/20 | 32,046 |
| Fixed test repeated after each request | Tail at most 1/20 | 164,790 |
| Sequential, below only | 20 | 41,917 |
| Sequential, either direction with the full allowance each | 20 | 71,187 |
| Sequential, either direction with equal shares | 40 | 35,216 |
| Four claims, either direction, equal shares | 160 | At most 31,759 |

The last row adds the four individual probabilities before rounding up.
It bounds the chance of at least one error even when the four claims
use the same requests. Each of the other rows rounds down.

## Why the split matters

For a target probability `p` and an alternative `q < p`, a failure
multiplies the evidence by `q/p` and a success by `(1-q)/(1-p)`.
At the target the expected multiplier is one. It decreases for higher
failure rates. For `q > p` the reasoning reverses. A fixed weighted
average of these nonnegative processes starts at one in each direction.
[Ville’s inequality](https://arxiv.org/html/2210.01948v2)
bounds the chance of ever crossing a threshold under the corresponding
null hypothesis. The two directions have separate bounds. Adding them
gives a bound on either crossing.

Register the claims and directions before sampling. Share one error
allowance across them. For a 1% target and 95% confidence,
[371 clean runs](R.05-llm-assistance-and-statistics.md#bounding-a-failure-rate)
apply to a single direction. Allowing either answer takes 453 clean runs.

This calculation covers a particular rate and horizon. It cannot
establish independence, detect shifted inputs, validate labels or
replace statistical review. Repeated prompts and retries within one
request do not supply independent observations.
