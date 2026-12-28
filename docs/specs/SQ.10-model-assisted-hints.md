---
sequent:
  id: "SQ.10"
  title: "Model-assisted hints"
  domain: assistance
  status: accepted
  priority: medium
  created: "2026-12-25"
  updated: "2026-12-28"
  tags: ["llm", "hints", "after-0.1"]
  depends_on: ["SQ.05", "SQ.06", "SQ.08", "R.05", "R.22"]
---

# SQ.10 - Model-assisted hints

## Overview

The offline interfaces below ship with the core library. The remaining milestone is planned.

When a claim is `unknown`, a language model can suggest the missing step. The prover then checks
it like any other fact. This work starts after 0.1. It lives in a separate package, so the core
never depends on a model.

## Requirements

### What a model may do

- **SQ10-R1** A generative model may propose a helper lemma, a stronger law, a
  termination measure or a draft contract. A stronger law must imply the original
  claim under the original assumptions. The checker must prove that implication too.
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

### Decision models

- **SQ10-R12** A decision model may rank a finite list of candidate IDs supplied by
  the host. A refused, missing, duplicate or unrecognised choice restores the original
  order. The model cannot add a candidate or change the counted budget. The checker
  must prove each hint it uses. Scores and confidence never enter a solver question.
- **SQ10-R13** Record the candidate list, selected order and model revision with the
  suggestion. Replay the accepted hints without a provider. Compare with the fixed
  order under the same budget and report any claims lost as well as those gained.

### Offline provider interfaces

- **SQ10-R14** `Sequent.DecisionModel` accepts a binary label, optional integer
  score from zero through 1,000 and an optional distribution over known
  labels in the same units. Probabilities must sum to 1,000. Reject unknown
  labels and malformed fields. Neither a score nor a probability denotes
  measured accuracy. The host owns the mapping and any call to a provider.
- **SQ10-R15** `Sequent.ProofAdvisor` reorders only labelled proposals supplied
  by the host. Require an exact permutation of unique binary IDs. Otherwise
  preserve the original order, including on timeout or refusal. Providers
  cannot add a step or specify a verdict. The tactic reader still checks
  every accepted step. Generating new lemmas remains separate work.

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
| SQ10-T6 | Try reordered, invented and repeated IDs, abstention and a timeout. Compare the budget and replay offline | not built, M8 | R12 R13 |
| SQ10-T7 | Invalid distributions, a confident wrong label, hostile rankings and offline tactic replay. | `providers_test.exs` | R14 R15 |

## Sources

- [R.05](../research/R.05-llm-assistance-and-statistics.md)
- [R.22](../research/R.22-verification-for-elixir-agents.md#where-jev-fits)
