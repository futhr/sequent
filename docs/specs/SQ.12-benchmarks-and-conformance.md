---
sequent:
  id: "SQ.12"
  title: "Benchmarks and conformance"
  domain: quality
  status: implemented
  priority: high
  created: "2026-12-25"
  updated: "2026-12-29"
  tags: ["benchmark", "conformance", "regression"]
  depends_on: ["SQ.05", "SQ.06", "R.01", "R.22"]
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
| Edits | 76 small edits with a known answer: 33 harmless, 41 that change something, 2 harmless ones out of reach | No real change is `same`. All 33 harmless ones are |
| Claims | 32 true claims about functions that look like real code: splitting an amount, permissions, sign-off, ranges, options. Each has a false twin | No twin proved, every twin refuted. All 32 true ones proved ([R.16](../research/R.16-claims-about-ordinary-code.md)) |
| Planted bugs | Those functions with one small change | Refuted, or reported as not covered |
| Constructs | One true and one false law for each row of [SQ.03](SQ.03-program-meaning.md) | Perfect |
| Generator | Random claims about expressions, about loops, and about functions with a `@requires`: `bench/generated.exs`, new seeds in each run of the long checks ([R.19](../research/R.19-random-claims.md)) | 0 false ones proved, 0 read differently from the VM |
| Random edits | Random pipelines before and after an edit of one step, half of them with a mistake: `bench/generated.exs --rewrites`, new seeds in each run of the long checks ([R.20](../research/R.20-loops-written-in-another-way.md)) | No `same`, and no remark about short lists, that a run contradicts |
| Reading | About 580 functions of the standard library that touch nothing, with random arguments. Then a sweep of Elixir, whose proofs are all run again: `bench/reading.exs`, new seeds in each run of the long checks | Nothing that was read or proved is contradicted by a run |
| History | Refactoring commits of `plug`, `decimal`, `jason`, `mint` and `nimble_options` | `same` is never contradicted by a run. Floor: 51 of 243 are `same` ([R.14](../research/R.14-comparing-versions-on-public-history.md)) |
| History, held out | The same rule for `ecto`, `gettext`, `nimble_parsec`, `makeup` and `earmark_parser` | Measured twice, and nothing was changed because of it: 367 of 845 are `same` and 259 more under a condition, but only 2 of 115 in commits of ordinary size ([R.17](../research/R.17-comparing-versions-held-out.md)) |
| History, third set | The same rule for `req`, `tesla`, `oban`, `floki` and `credo` | Not looked at until there is a reason to expect a better result |
| Rules | Sets of 5 to 200 rules with known answers | Perfect. From M6 |
| New laws | At least 20 laws written by someone who did not write the prover, each with a false twin | Compare before release in M5. Use fresh cases for M7. |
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

The floor was 56 of 247 until 2026-12-29. Four of these functions, all in `mint`, had not been edited. Their clauses are made from a map, and
their order changed from one compilation to the next (SQ13-R31). They were `same`, of course. The number of such functions was
not the same each time either: `mint` had 60, 62 or 64 edited functions, and really has 56. Compiled in a fixed order,
the version of Sequent that set the floor reaches 52 of 243.

One of these 52 was lost for a good reason, so the floor is 51. Since `83a6250`, an append to a list that may be improper is left open, because a
proof about one was wrong ([R.24](../research/R.24-improper-append.md)). `Jason.Codegen.encode_pair/2` in commit `6601202a93` is `same` right before
that change and `open` right after it, and no other answer about `jason` differs. The functions that nobody had edited hid this loss.

## Requirements

- **SQ12-R1** Held-out problems are never opened to tune the search. If one is studied, it moves to the
  tuning set, with a note.
- **SQ12-R2** Every published score names the set, its commit, the version of Sequent, the budgets and
  the machine.
- **SQ12-R3** Whatever does not load counts as not proved, and is counted.
- **SQ12-R4** Third-party code and TIP files are fetched at a fixed commit, whose name is a digest of all it
  contains. A tag that was moved to another commit ends the fetch. Nothing is copied into this repository.
- **SQ12-R5** The long checks run the TIP sets twice, in two processes. Different verdicts fail it.
- **SQ12-R6** A copy of the edits, the claims and the laws about loops, with other names and in another order, gives the same
  verdicts.
- **SQ12-R7** The history set reports its times as median, ninth decile and slowest. They are compared with the last release on
  the same machine only.
- **SQ12-R8** The TIP sets run on Linux and on macOS, and have to reach the same floors on both.
- **SQ12-R9** The history set reports how many functions returned a value in their random runs. One that returned
  fewer than 30 times counts as hardly tested, one that never did as not tested.
- **SQ12-R10** The job fails when something false was proved or when a score is below its floor. The floors stand in
  `bench/score.exs`. One is lowered only by a commit that changes this document and gives the reason.
- **SQ12-R11** The history set follows the rule above. The commits that it chose are kept as a digest. When it is
  fetched again and the rule chooses other ones, the job ends with an error.

### Local timings

- **SQ12-R12** `mix bench` must run Benchee on fixed local inputs with one worker and a warm-up. Measure reading,
  evaluation, problem construction, solving, proof generation and checking separately. Run the same sweep with and
  without cached solver responses and require identical verdicts. Measure the digest of
  the two claims from that sweep with and without a pinned reference. Check that the
  digests differ and that each is repeatable. Record the input, versions, machine, budgets,
  sample counts, median, 90th percentile and maximum in a Markdown page for HexDocs. An unexpected
  result or missing engine must stop the run before it replaces the page. Building the docs must never run the benchmarks.
- **SQ12-R13** Record median bytes allocated per operation for reading, symbolic
  evaluation, both problem sizes and the two digest operations. Only report memory
  for work done in the measured process. Keep memory and timing samples separate.

### Release comparison

The [initial comparison](../research/R.22-verification-for-elixir-agents.md)
used examples chosen by the author. It cannot settle the release decision.
Use the independent laws from the new laws set before the first stable release.
Pair each with a faulty implementation or false claim. Freeze the expected
answers and budgets before running either tool. Do not tune on this set.

- **SQ12-R14** Compare the same Elixir tasks with Lynx and any competing tool
  that accepts the same inputs. Report policy engines separately when a
  translation is needed. Measure checked proofs and VM-replayed failures per
  case. Record every unsupported, aborted or unproved case as unanswered.
  Require at least 20 independent pairs, two repeatable runs, no incorrect
  answers from Sequent and no lost answers against any comparator. For each
  comparator require a strict advantage in answered cases or fewer cases
  needing handwritten proofs at equal coverage. A tie is insufficient.
- **SQ12-R15** `mix release.review` checks the recorded results against these
  criteria and the committed candidate. Include `lib`, `priv/cpc`, `mix.lock`,
  `config` and `mix.exs` in the source digest. Ignore only the version value
  that release preparation changes in `mix.exs`. Require a named independent
  reviewer and a nonempty research note. Each case must report exactly the
  tools in `versions`. Identifiers must be distinct after trimming spaces.
  Reviewers check the inputs, trust boundaries, false positives, effort,
  stability and costs in that note. A command can check
  the recorded comparison. It cannot establish that the comparison was fair.

### Development cases

- **SQ12-R16** Keep the claim about a helper, the claim about its caller and
  the claim about an ordered sequence of calls separate. For the display
  exercise, a correct increment must still be proved when a caller applies
  it to an old reading. The caller must be refuted. Reproduce the error
  with two reads before either update, and prove the same sequence safe
  when the caller uses the current value. Check the false claims again
  without random inputs. This exercise counts toward regression testing
  only. A proof about the supplied orders says nothing about other schedules.

## Testing strategy

| Test | Verifies | Where | Covers |
|------|----------|-------|--------|
| SQ12-T1 | Something false that was proved is a failure, and so is a score below its floor. The floors in the code are the ones in this document | `test/bench/score_test.exs` | R10 |
| SQ12-T2 | The score is divided by the number of files, so a problem that cannot be written down or compiled lowers it. One of the 86 in `isaplanner` is such a problem | `bench/tip.exs` | R3 |
| SQ12-T3 | Both scripts compare the commit before they use anything | `bench/tip.exs` `bench/history.exs` | R4 |
| SQ12-T4 | A score begins with the set, its commit, all versions, the limits and the machine. The history set ends with times and with the number of functions that returned | `test/bench/score_test.exs` | R2 R7 R9 |
| SQ12-T5 | The long checks compare two runs of TIP. A copy of the claims has other names. The edits run without random inputs, both before and after renaming. Neither run may prove a harmful edit unchanged | `renamed_test.exs` `long-checks.yml` | R5 R6 |
| SQ12-T6 | The long checks for TIP, on both systems | `long-checks.yml` | R8 |
| SQ12-T7 | The digest of what was selected is compared. No test can show that nobody looked at a held-out problem, so this stays a rule for people | `bench/history.exs` | R1 R11 |
| SQ12-T8 | Check the measured answers and the published table, including the limits and the ExDoc entry | `test/bench/performance_test.exs` | R12 |
| SQ12-T9 | The claim set has at least 32 true laws and as many false twins. Removing any expected answer fails the test | `claims_test.exs` | R3 R10 |
| SQ12-T10 | The report includes allocations for the six local stages and excludes work in solver, checker and sweep processes | `test/bench/performance_test.exs` | R13 |
| SQ12-T11 | Reject a tie, a lost answer, incorrect or unstable results, duplicate cases, unlisted tools, a small study and stale source or build settings | `release_test.exs` | R14 R15 |
| SQ12-T12 | A stale reading breaks the update and the overlapping calls. Check the example against both call orders and keep the correct helper and caller proved. | `display_test.exs` | R16 |

## Sources

- [TIP benchmarks](https://github.com/tip-org/benchmarks), BSD-3-Clause
- [R.22](../research/R.22-verification-for-elixir-agents.md#decision-and-release-status)
- [R.01](../research/R.01-feasibility-on-real-code.md),
  [R.02](../research/R.02-prior-art-in-automatic-induction.md),
  [R.16](../research/R.16-claims-about-ordinary-code.md)
