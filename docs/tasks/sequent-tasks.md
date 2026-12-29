# Tasks

Work is ordered by value and risk: first what needs nothing written, then contracts. Each milestone
ends with an exit test. If the test fails, the next milestone does not start and the plan is
reviewed. The [specs](../specs/README.md) define behaviour, and the
[research notes](../research/README.md) say why.

A box is ticked when the work is done and its tests pass, not before.

| # | Milestone | What a user gets | Status |
|---|-----------|------------------|--------|
| E | Evaluation | Evidence that this can work | Done |
| M0 | Foundation | A repository that checks itself | CI passed on the published base |
| M1 | Trustworthy reading | A report: never raises, keeps its `@spec` | Works. One number of its exit test is just missed |
| M2 | Same behaviour as before | `mix sequent --against main` | Works. Missed its exit test |
| M3 | Contracts, laws and induction | Claims about money, permissions, state | Done |
| M4 | Daily use | Fast, cached, clear messages | Works. Too slow for its exit test, and people have not tried it |
| M5 | Use on real projects, then 0.1 | The first stable release | Blocked pending comparative and field evidence |
| M6 | Rules as data | Questions about policies and prices at run time | After 0.1 |
| M7 | Coverage, Lean and receipts | Harder claims, results that others can check | After 0.1 |
| M8 | Hints from a language model | Fewer unknowns | Offline ranking available. Hint generation pending |
| M9 | Statistical estimates | Evidence for what cannot be proved | Labelled counts available. Inference pending |

## E - Evaluation

Done with two throwaway prototypes. Neither they nor the code they were tried on is part
of this repository.

- [x] A typed prover for pure functions: 24 of 33 laws, and 0 of 223 false ones after strict rules
      ([R.01](../research/R.01-feasibility-on-real-code.md), [R.07](../research/R.07-attack-on-the-prototype.md)).
- [x] An engine whose answers another program can check ([R.04](../research/R.04-engine-choice.md)).
- [x] A survey of where proofs would have helped ([R.08](../research/R.08-where-it-helps.md)).
- [x] Reading with unknown parts instead of refusing: 209 of 210 pure functions of one library
      ([R.09](../research/R.09-open-world-reading.md)).
- [x] Comparing versions: 147 of 433 edited functions `same`, none contradicted
      ([R.10](../research/R.10-versions-and-rules.md)).
- [x] Questions about 5 to 200 rules: 15 of 15 ([R.10](../research/R.10-versions-and-rules.md)).
- [x] Separate program or inside the VM ([R.12](../research/R.12-separate-program-or-inside-the-vm.md)).
- [x] Induction without a typed layer ([R.13](../research/R.13-induction-on-open-values.md)).

## M0 - Foundation

> Specs: SQ.01.

- [x] Name: Sequent. Licence: Apache-2.0.
- [x] Every requirement has a test in its spec, and every open design question has an answer.
- [x] Mix project: formatter, Credo, Dialyzer, Doctor, dependency audits, ExDoc, `mix check`, changelog.
- [x] [Hosted CI](https://github.com/futhr/sequent/actions/runs/52148096714)
      passed on the published base revision `563ee97`. Linux covered Elixir
      1.18 through 1.20, including an ARM job and a small image. macOS
      covered 1.20. Older macOS versions of Elixir were tested locally.
- [x] A check of the documents: links, requirement numbers, and test coverage of requirements.
- [x] Traps, attack laws and edits with a known answer in `test/`.

**Exit test:** `mix check` passes, and fails when a false law is marked as proved by hand.

## M1 - Trustworthy reading

> Specs: SQ.02 (reading), SQ.03, SQ.04, SQ.05 (running), SQ.06, SQ.07, SQ.09 (sweep).

- [x] The reader for `:elixir_v1`, with version checks.
- [x] The evaluator: any value, any way not to return, effects in order, known values computed, sites.
- [x] The primitives, each compared with the VM on awkward input: 112 models, and 86 functions that walk through a list or a map.
- [x] Purity by allowed lists at every level, with a trap in every position.
- [x] cvc5 sessions, `mix sequent.setup`, and the tests with a fake engine.
- [x] A checked proof for every closed answer. None is missing for the 3,220 answers about five public libraries and Elixir itself.
- [x] The random generator, on every change and each night.
- [x] `mix sequent --sweep`, compared with real runs.

**Exit test:** 99% of the public functions of the reading set are read. No false law is proved, by hand
or from 100,000 generated ones. No sweep answer is contradicted by a run. Every unknown part has a
name and a position. Linux and macOS agree.

**Stop if** a new kind of false proof is still found in the last two weeks of the milestone.

**Result:** 98.8% of the 3,526 public functions of `elixir`, `ex_unit` and `mix` are read. The other 44 are longer than the 6,000 steps that
one question has, and get `unknown` with that reason. So this number is just missed. The sweep of `elixir` proves 653 claims without a
condition. Each was run again with 1,000 other inputs, and none was contradicted. The rest of the test is passed, on macOS and on Linux.

**About the stop rule:** the last new kinds of false proof were found late, and all of them have to do with regular expressions
([R.21](../research/R.21-regular-expressions.md)). One came up when the whole library was compared with the real functions, the other
one when the tests ran with Elixir 1.20.5. Both comparisons now run each night, with other inputs and with the newest versions. An attack by somebody else is
part of M5, and 0.1 does not come before it.

## M2 - Same behaviour as before

> Specs: SQ.13, SQ.09.

- [x] The history set, fixed by its written rule before the first run.
- [x] The earlier version from Git, compiled without touching the working tree.
- [x] Functions known by content, assumptions between edited functions, replaced helpers.
- [x] The tested list of library equalities, and induction for loops that were written in another way.
- [x] Both real versions on random input. `different` only after a real run.
- [x] Comparison on short lists for rewritten loops.
- [x] Conditions for changed functions that are called without being named.
- [x] A private function judged by its callers.
- [x] `mix sequent --against`, exit codes, messages, JSON.

**Exit test:** no `same` is wrong, on the edits and on the history set. At least a third of the edited
functions in the history set are `same`. The median is under 200 ms for each function, proof included.

**Stop if** fewer than a quarter are `same`. In the prototype it was 34% on the library it was tuned on
and 20% on two others, so this is the main risk.

**Result:** missed. No `same` was wrong and the median is under 200 ms, but only 56 of 247 are `same`: 23%,
where a third was asked and a quarter was the limit. The review is
[R.14](../research/R.14-comparing-versions-on-public-history.md). It keeps the comparison, moves induction to
the front, and measures again on five libraries that nobody has looked at.

**Second result:** 574 of 845 there, but nearly all of them in nine large commits. In commits of ordinary size it is 4 of 115. So the
comparison is presented only as a way to find differences. [R.17](../research/R.17-comparing-versions-held-out.md) says why the rule
was wrong and what counts from now on.

**Measured again** on 2026-12-27, with all repairs since then: 367 of 845 are `same`, 259 more hold under a condition, and in commits of
ordinary size it is 2 of 115. The earlier number was too high, because 195 answers had left out a condition.

## M3 - Contracts, laws and induction

> Specs: SQ.02, SQ.05, SQ.06.

- [x] The public induction problems on open values: 76 of 86 and 62 of 74, where the typed prototype
      had 62 and 31 ([R.15](../research/R.15-facts-found-by-running.md)).
- [x] The claim set: 32 claims about ordinary code, each with a false twin ([R.16](../research/R.16-claims-about-ordinary-code.md)).
- [x] Contracts, laws and ghosts with equal bytecode on every supported version, also on private
      functions.
- [x] The twin module, and random runs with shrinking.
- [x] Gates for termination, for not returning and for emptiness, each with its traps written first.
- [x] The fixed list of inductions, facts that are found by running, laws that use other laws.
- [x] Models that a project adds. They are named in `.sequent.exs`, so there is no second file for assumptions.

**Exit test:** no false law is proved. At least 25 of the 30 true claims in the claim set are proved,
three of them of the kind "the parts add up to the total". The induction problems reach at least
nine tenths of what the typed prototype reached.

## M4 - Daily use

> Specs: SQ.08, SQ.09.

- [x] Answers of earlier runs, for modules and for single questions, and reading only the modules that changed.
- [x] `Sequent.ExUnit`, and `.sequent.exs` for claims that are accepted without a proof.
- [x] `--explain`, with a case on which the proof is stuck.
- [x] `--watch`.
- [x] The caller handles every answer.
- [x] `@raises` for functions that raise on purpose, and `@example` for rare inputs.

**Exit test:** on one public library, an edit gets final verdicts within 200 ms (median over 50 edits
from its history). Three people who are new to the tool each sort ten messages, drawn at random, into
"change the code" and "change the claim", with at most one mistake each. On 40 pairs of caller and
callee, no missing answer is overlooked and none is invented.

**Answers without a clause:** passed on 46 pairs, `test/sequent/unhandled_test.exs`.

**Sorting messages:** open. It needs three people.

**Speed:** missed. Over 16 edits each, the median is 0.9 s for `jason` and 2.7 s for `mint`
([SQ.08](../specs/SQ.08-incremental-checking-and-receipts.md)). Keeping answers does what it can: a round that touches nothing takes 25
ms. What is left are functions with hundreds of places that can go wrong. The way on is to ask fewer questions about them.

## M5 - Use on real projects, then 0.1

- [x] [Compare a helper, a callback and two clients](../research/R.23-what-a-counterexample-shows.md).
      [Count compiler disagreements](../research/R.24-improper-append.md) in generated checks.
- [x] [Compare a fold with an explicit loop](../research/R.25-a-fold-without-a-rewrite.md)
      in Sequent and Lynx, including a change that loses the starting value.
- [x] [Compare a boundary test, Lynx and Sequent](../research/R.27-when-a-patch-changes-its-test.md)
      on the same edits, including a weaker rule and a weaker implementation.
- [x] [Check proposed proof steps](../research/R.26-custom-proof-tactics.md)
      on a recursive law and its faulty variants.
- [ ] Run the [release comparison](../specs/SQ.12-benchmarks-and-conformance.md#release-comparison)
      against Lynx on independently selected claims and their false twins.
- [x] [A worked policy change](../../guides/reviewing-agent-changes.md) checks a
      permitted extension and catches changes to the pinned reference in CI.
- [x] [Count newly allowed and newly denied inputs](../research/R.27-when-a-patch-changes-its-test.md)
      against a protected truth table, including an edited requirement.
- [ ] Run `--against` on real revisions in every project with a source
      check, across at least three projects. Record both revisions, the
      changed functions, verdicts, replayed calls, cost and any misses.
      Keep unsupported edits in the denominator. Count an unchanged
      checkout only as a timing sample.
- [x] Check ten critical modules without a runtime dependency. The
      verification profiles cover 41 source laws. The inputs and
      certificate logs stay with the projects that own the code.
- [ ] Someone who did not write the prover attacks it again.
- [x] [Guides](../../guides/getting-started.md) cover the first sweep, the first contract, unknowns and the limits of a proof.
- [x] Seven [Livebooks](../../README.md#try-it-in-livebook) run against the checkout and ship with HexDocs.
- [x] [Release tooling](../../CONTRIBUTING.md#prepare-a-release) prepares the Hex archive, version commit and local tag.
- [ ] The maintainer publishes the first stable release after the exit test.

### Release criteria

Numbered development packages are for evaluation while this work continues.
Stable release requires a demonstrated advantage on matched tasks, at least one
real defect or unintended change that tests missed, and no open soundness
issue. [R.22](../research/R.22-verification-for-elixir-agents.md) is a pilot.
It supplies no independent release evidence.

If the revision review across those projects and ten critical modules
finds no real defect or unintended change that tests missed, publish
the results as research and keep the release on hold. Deliberate
mutations establish sensitivity only.

## M6 - Rules as data

> Specs: SQ.14.

- [ ] Entry point, fixed questions, replay, limits on hostile input.
- [ ] One real policy engine and one real price model.

**Exit test:** sets of 5 to 200 rules are answered at least as well as in R.10. Every refutation is
confirmed by a run, and a full search agrees on small sets.

## M7 - Coverage, Lean and receipts

> Specs: SQ.05, SQ.06, SQ.07, SQ.08.

- [ ] Running totals, slices and the bytes of a binary, integers of several bytes.
- [ ] Measures for functions that call each other, for pairs of arguments, and for one element of a tuple. Until then such a function
      gets no better answer than "holds whenever it returns".
- [ ] The functions for two sets, such as `MapSet.union/2`, and facts about more list functions of the library.
- [ ] Ready claims for money and for state machines.
- [ ] A report of code changes that no claim notices.
- [ ] A report of `<<x::n>>` where the value may not fit in `n` bits.
- [ ] `--confirm lean`, receipts, and `--check`.
- [ ] `@covers`, which names the requirement that a claim comes from, and `failed?(call)` in `@ensures`.

**Exit test:** at least half of 20 new laws written by someone else are proved. Use a fresh set after M5. Lean rejects no proof of
the claim set. A second person checks a receipt on another machine and gets the same bytes.

## M8 - Hints from a language model

> Specs: SQ.10. Inference belongs to the host.

- [x] Validate a saved ranking without contacting a provider. The
      [tactic notebook](../../notebooks/custom-tactics.livemd) replays it offline.

- [ ] Compare fixed candidate ordering with model ranking and generated hints.
      Repeat accepted hints offline against the original claims.

**Exit test:** hints close at least a quarter of the remaining unknowns, and a hostile provider never
causes `proved`.

## M9 - Statistical estimates

> Specs: SQ.11. The statistical decision rule still needs review.

- [x] Measure incorrect approvals, refusals and unavailable replies under a fixed
      decision policy. Reject mixed model, dataset or policy revisions.
- [x] [Count first crossings](../research/R.28-two-directions.md) for a
      fixed plan, repeated looks, two directions and four claims.
- [ ] Implement the statistical API and ledger. Check further rates and
      horizons and obtain independent statistical review.

**Exit test:** a statistician approved the rule, and simulations hold the promised error rate.
