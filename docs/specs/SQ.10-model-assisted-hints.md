---
sequent:
  id: "SQ.10"
  title: "Model-assisted hints"
  domain: assistance
  status: draft
  priority: medium
  created: "2026-12-25"
  updated: "2026-12-26"
  tags: ["llm", "hints", "after-0.1"]
  depends_on: ["SQ.05", "SQ.06", "SQ.08", "R.05"]
---

# SQ.10 - Model-assisted hints

## Overview

When a claim is `unknown`, a language model can suggest the missing step. The prover then checks
it like any other fact. This work starts after 0.1. It lives in a separate package, so the core
never depends on a model.

## Requirements

### What a model may do

- **SQ10-R1** It returns only typed candidates: a helper lemma, a stronger law to prove instead, a
  termination measure, or a draft contract.
- **SQ10-R2** It never sets, changes or explains away a verdict.
- **SQ10-R3** The claim is rebuilt from the source for each check. A changed claim is an error, not a
  proof.
- **SQ10-R4** A candidate is an Elixir expression, parsed as data. It may use the names in the claim and
  the allowed list of [SQ.03](SQ.03-program-meaning.md), and nothing else. It is read by the same
  evaluator as any contract. Its text never reaches the engine.
- **SQ10-R5** A candidate is first run on real inputs, then proved. One that is not proved is dropped.
- **SQ10-R6** A draft contract does nothing until a person puts it in the source. It is shown with the
  small code changes that it would catch.

### Repeatability

- **SQ10-R7** Accepted hints are committed in `priv/sequent/hints.exs`, with the key of their claim.
- **SQ10-R8** A normal run and CI never call a model. An outdated hint gives `unknown`, kind
  `stale_hint`.
- **SQ10-R9** The report shows how many claims were proved without hints.

### Privacy and cost

- **SQ10-R10** Nothing is sent anywhere unless the user runs `mix sequent.suggest`. It shows what will be
  sent, and asks.
- **SQ10-R11** The host supplies the provider through a behaviour. Keys, prices, retries and batching stay
  there.

```elixir
@callback propose(request :: map()) ::
            {:ok, candidates :: [map()], meta :: map()}
            | {:error, :refused | :truncated | :invalid | :timeout | term()}
```

## Tricks and their checks

| Trick | Check |
|-------|-------|
| Admit a step | A candidate has no form for it; SQ06-R14 |
| Weaken the contract | SQ10-R3 |
| Contradictory assumptions | SQ06-R9, SQ06-R10 |
| A claim that says nothing | SQ06-R17 |
| A claim that repeats the code | Shown to the person who reviews the draft |

## Exit test

On the claims that 0.1 leaves `unknown`, hints must close at least a quarter. If they do not, the
package is not released.

## Testing strategy

| Test | Verifies | Where | Covers |
|------|----------|-------|--------|
| SQ10-T1 | A provider that returns each trick above never causes `proved` | not built, M8 | R1 R2 R3 R5 |
| SQ10-T2 | Candidates with a call to `System.cmd/2`, an unknown name, and engine syntax | not built, M8 | R4 |
| SQ10-T3 | A run without network gives the same verdicts, and no draft changes one | not built, M8 | R6 R8 R9 |
| SQ10-T4 | An edited function turns its hint stale | not built, M8 | R7 R8 |
| SQ10-T5 | A recorded request holds what was shown to the user, and nothing more | not built, M8 | R10 R11 |

## Sources

- [R.05](../research/R.05-llm-assistance-and-statistics.md)
