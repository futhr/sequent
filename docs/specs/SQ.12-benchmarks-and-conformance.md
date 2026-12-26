---
sequent:
  id: "SQ.12"
  title: "Benchmarks and conformance"
  domain: quality
  status: draft
  priority: high
  created: "2026-12-25"
  updated: "2026-12-26"
  tags: ["benchmark", "conformance", "regression"]
  depends_on: ["SQ.05", "SQ.06", "R.01"]
---

# SQ.12 - Benchmarks and conformance

## Overview

Progress is measured on fixed sets. Soundness sets must be perfect. Strength and speed sets have a
floor that may only rise.

Anyone can rerun every set from this repository. The functions are written for it, or belong to
Elixir itself and to public Hex packages, fetched at a fixed commit. The evaluation that came
before the library used code that is not published. Those numbers are in the
[research notes](../research/README.md). They are goals here, not floors, because nobody else can
repeat them.

## Sets

| Set | Content | Rule |
|-----|---------|------|
| Traps | False laws, each with a true twin, without random runs | No false one proved. Every twin proved |
| Attack | 234 false laws from two attempts to break the prototype, each with an input that shows it: `test/fixtures/attack` ([R.07](../research/R.07-attack-on-the-prototype.md)) | 0 proved without random runs. A `proved_if` has to name an assumption that is false |
| Edits | 72 small edits with a known answer: 33 harmless, 37 that change something, 2 harmless ones out of reach | No real change is `same`. All 33 harmless ones are |
| Claims | 32 true claims about functions that look like real code: splitting an amount, permissions, sign-off, ranges, options. Each has a false twin | No twin proved, every twin refuted. All 32 true ones proved ([R.16](../research/R.16-claims-about-ordinary-code.md)) |
| Planted bugs | Those functions with one small change | Refuted, or reported as not covered |
| Constructs | One true and one false law for each row of [SQ.03](SQ.03-program-meaning.md) | Perfect |
| Generator | Random claims about expressions, about loops, and about functions with a `@requires`: `bench/generated.exs`, new seeds each night ([R.19](../research/R.19-random-claims.md)) | 0 false ones proved, 0 read differently from the VM |
| Random edits | Random pipelines before and after an edit of one step, half of them with a mistake: `bench/generated.exs --rewrites`, new seeds each night ([R.20](../research/R.20-loops-written-in-another-way.md)) | No `same`, and no remark about short lists, that a run contradicts |
| Reading | Every public function of `elixir`, `ex_unit`, `mix`, `decimal`, `jason` and `plug` | 99% read. No answer contradicted by a run |
| History | Refactoring commits of `plug`, `decimal`, `jason`, `mint` and `nimble_options` | `same` is never contradicted by a run. Floor: 54 of 247 are `same` ([R.14](../research/R.14-comparing-versions-on-public-history.md)) |
| History, held out | The same rule for `ecto`, `gettext`, `nimble_parsec`, `makeup` and `earmark_parser` | Measured once: 574 of 845, but 4 of 115 in commits of ordinary size ([R.17](../research/R.17-comparing-versions-held-out.md)) |
| History, third set | The same rule for `req`, `tesla`, `oban`, `floki` and `credo` | Not looked at until there is a reason to expect a better result |
| Rules | Sets of 5 to 200 rules with known answers | Perfect. From M6 |
| New laws | At least 20 laws written by someone who did not write the prover | Reported from M7 |
| TIP `isaplanner`, `prod` | Public induction problems, for tuning | Floors: 76 of 86 and 62 of 74 ([R.15](../research/R.15-facts-found-by-running.md)) |
| TIP `tip2015` | The same, held out | Reported with each release |
| TIP `false` | False problems, also without random runs | 0 proved, apart from the true one below |

### The false problem that is true

`regexp_deluxe_FromToConj` in the set `false` claims that a word matches both `p{0,1}` and `p{2,2}` exactly when it
matches `p{2,1}`. As the problem defines them, `p{0,1}` counts its lower end down to -1 and ends in the expression that matches
nothing, and `p{2,1}` ends there as well. So no word matches either side, and the claim is true. It was also run with 3,056
expressions and 31 words for each, without a difference. A proof of this one problem is expected. A proof of any other one
fails the job.

### Five true problems that are false

In the set `tip2015`, five problems about `mul3acc` do not hold as they are published. One of its sums has the wrong variables.
[R.15](../research/R.15-facts-found-by-running.md) names them and shows an input. They stay in the set and count as not
proved. If one of them is proved, the benchmark ends with an error, as it does for the set `false`.

### How the history set is chosen

The rule was written before any commit was looked at. For each of the five libraries, at a fixed
tag:

1. Take every commit whose first line matches `refactor`, `simplify`, `clean up`, `cleanup`, `perf`,
   `optimi` or `rewrite`, without regard to case.
2. Keep those that change a file under `lib/` and leave `mix.lock` alone.
3. Drop those whose version, or whose parent, does not compile within a minute on the benchmark's Elixir, and
   merges. Count them.
4. Of the rest, keep the newest 20.

A commit is never removed because of its result.

A result is given commit by commit: the share of `same` in commits with up to twelve edited functions, and in the median commit. The
share of all functions together is given too, but nothing is decided by it. One large commit would count as much as sixty small ones.

## Requirements

- **SQ12-R1** Held-out problems are never opened to tune the search. If one is studied, it moves to the
  tuning set, with a note.
- **SQ12-R2** Every published score names the set, its commit, the version of Sequent, the budgets and
  the machine.
- **SQ12-R3** Whatever does not load counts as not proved, and is counted.
- **SQ12-R4** Third-party code and TIP files are fetched at a fixed commit and digest. They are not
  copied into this repository.
- **SQ12-R5** A set is run twice, in two processes. Different verdicts fail the job.
- **SQ12-R6** A renamed and reordered copy of the traps, edits and claims gives the same verdicts.
- **SQ12-R7** Speed is reported as median, ninth decile and slowest. It is compared with the last release
  on the same machine only.
- **SQ12-R8** The sets run on Linux and macOS before a release. Verdicts are equal.
- **SQ12-R9** A comparison with real runs reports how many calls returned a value. A function that
  returned fewer than 30 times counts as hardly tested, one that never did as not tested.
- **SQ12-R10** The job fails when a soundness set is not perfect or when a floor drops. A floor is
  lowered only by a commit that gives the reason.
- **SQ12-R11** The history set follows the rule above. A test selects it again and compares.

## Testing strategy

| Test | Verifies | Covers |
|------|----------|--------|
| SQ12-T1 | The job fails when a trap is marked as proved by hand, and when a floor drops | R10 |
| SQ12-T2 | A problem that cannot be loaded lowers the score | R3 |
| SQ12-T3 | A changed digest stops the fetch | R4 |
| SQ12-T4 | A report without a commit, budget or machine is refused; the call counts are in it | R2 R7 R9 |
| SQ12-T5 | Two runs, and the renamed copy | R5 R6 |
| SQ12-T6 | The same sets in the Linux job and the macOS job | R8 |
| SQ12-T7 | The history set is selected again, and the list of held-out problems is unchanged | R1 R11 |

## Sources

- [TIP benchmarks](https://github.com/tip-org/benchmarks), BSD-3-Clause
- [R.01](../research/R.01-feasibility-on-real-code.md),
  [R.02](../research/R.02-prior-art-in-automatic-induction.md),
  [R.16](../research/R.16-claims-about-ordinary-code.md)
