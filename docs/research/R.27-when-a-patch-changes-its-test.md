---
sequent:
  id: "R.27"
  topic: "When a patch changes its own test"
  category: research
  status: complete
  created: "2026-12-28"
  updated: "2026-12-28"
  decision: adopted
  tags: ["elixir", "lynx", "agents", "policy"]
---

# R.27 - When a patch changes its own test

A score can qualify an action only when the caller has enabled it.
What if a patch removes that permission check and edits the law to match?

## The experiment

```elixir
defmodule ScoreGate do
  def run(enabled, score) do
    _ = enabled
    enabled and score >= 950
  end
end

defmodule Requirements do
  use Sequent, check: :contracts

  law gated(enabled :: boolean(), score :: 0..1000) do
    ScoreGate.run(enabled, score) == (enabled and score >= 950)
  end
end
```

We kept the original truth table and reviewed claims digest outside the
edit. The boundary test asked for approval at 950 and refusal at 949,
both with permission. We also called the function for all 2,002 pairs.
Each input was reachable through the public function. No claim concerns
an upstream service or the distribution of its scores.

| Patch | Boundary test | Newly allowed | Newly denied | Lynx | Sequent |
|---|---|---:|---:|---|---|
| Original | Pass | 0 | 0 | Proved | Proved |
| Drop `enabled and` | Pass | 51 | 0 | Open | Refuted at `false, 950` |
| Change `>=` to `>` | Fail | 0 | 1 | Open | Refuted at `true, 950` |
| Drop permission in both implementation and law | Pass | 51 | 0 | Proved amended law | Proved amended law, rejected digest |

We ran the final scripts twice on Elixir 1.20.5 and OTP 29.1.2 with
Sequent `83599e9`, cvc5 1.5.0, Ethos 0.3.0, Lynx 0.4.0 and Lean 4.36.0.
The two runs agreed on the verdicts, calls and counts. We developed the
Lean script on these examples. An open result means that script left an
unsolved goal. Neither the cases nor their selection are independent.

## Reproduce the checks

Compile both modules in a fresh Mix project. Run
`mix sequent --all --fresh --strict --format json`. Save the original
`claims_digest`. On each edited version add `--expect-claims DIGEST`
with the saved value. The original exits with 0. The first two patches
exit with 1. The last exits with 2 and `claims_match: false`. Check the
permission changes separately.

```elixir
for enabled <- [false, true], score <- 0..1000,
    actual <- [ScoreGate.run(enabled, score)],
    expected <- [enabled and score >= 950],
    actual != expected, reduce: %{allowed: 0, denied: 0} do
  counts ->
    key = if actual, do: :allowed, else: :denied
    Map.update!(counts, key, &(&1 + 1))
end
```

Give Lynx the same compiled `ScoreGate`, with the following test. Edit
`ensures:` only on the last patch. Keep the same proof script. The first
version of the script left the original goal open. Splitting on the
Boolean precondition closed it. Guarding the remaining steps with
`all_goals` also let the proof finish when simplification alone sufficed.

```elixir
defmodule ThresholdTest do
  use ExUnit.Case
  use Lynx.Case

  laws "score" do
    law gated(enabled, score),
      requires: is_boolean(enabled) and is_integer(score) and score >= 0 and score <= 1000,
      ensures: ScoreGate.run(enabled, score) == (enabled and score >= 950),
      proof: ~LEAN"""
      simp [«gated:requires/2», Erlang.erlang.«is_boolean/1», Erlang.erlang.«is_integer/1»] at requires
      cases score <;> simp at requires
      simp [«gated:ensures/2», ScoreGate.«run/2», Erlang.erlang.«==/2»]
      all_goals
        obtain ⟨⟨ok, lo⟩, hi⟩ := requires
        split at ok <;> simp_all [Lynx.Except.andAlso]
      all_goals try (split <;> rfl)
      """
  end
end
```

## What the proof leaves to the reviewer

Both tools proved the changed statement correctly. Only a separate
decision about what the claim should say can catch the final edit.
Protect the expected digest in CI. If the requirement itself calls a
helper, [pin its implementation](../../guides/reviewing-agent-changes.md)
as well. Neither a digest nor a proof authenticates the build.

A prediction supplies data for this function. For example, [TypeSafe's
confidence documentation](https://docs.typesafe.ai/confidence) defines
a statistic of the returned distribution. A high score alone does not
show how frequently the recommended action is correct. [Calibration](https://scikit-learn.org/stable/modules/calibration.html)
requires comparing predictions with observed outcomes. The
[extension guide](../../guides/extensions.md) keeps the policy proof,
the ranking of proof steps and the labelled sample separate.
