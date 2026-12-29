---
sequent:
  id: "SQ.01"
  title: "Scope and verdicts"
  domain: core
  status: implemented
  priority: critical
  created: "2026-12-25"
  updated: "2026-12-29"
  tags: ["scope", "verdicts", "claims"]
  depends_on: ["R.01", "R.06", "R.08", "R.09", "R.22"]
---

# SQ.01 - Scope and verdicts

## Overview

Sequent helps developers and coding agents check an Elixir patch against a
reviewed requirement. It checks compiled functions. A reviewer decides
whether the claims express the intended behaviour. [SQ.09](SQ.09-developer-interface.md#keeping-the-reviewed-claims)
defines how CI can detect a change to those claims.

A policy can take a model's recommendation as input. A proof covers how the
policy handles the declared inputs. It gives no estimate of the model's accuracy.
This spec defines the scope and meaning of each verdict.

## Words used in the specs

| Word | Meaning |
|------|---------|
| Claim | One question with one answer: a contract, a law, "never raises", "same as before" |
| Allowed input | Arguments that fit the `@spec` and pass `@requires` |
| Does not return | The call raises, throws, exits, or runs forever |
| Unknown part | A call or construct that Sequent does not understand. It may return anything, or not return |
| Site | A place in the source where a call may fail to return: file, line, and what is missing there |
| Pure | Same input, same answer, and no effect on anything outside |
| Edited function | A function whose own compiled text differs between two versions |

## Checks and planned work

| Use | What a developer writes | Spec |
|-----|-------------------------|------|
| Same behaviour as before | Nothing | [SQ.13](SQ.13-same-behaviour.md) |
| Never raises, keeps its `@spec` | Nothing | [SQ.09](SQ.09-developer-interface.md) |
| The caller handles every answer | Nothing | [SQ.09](SQ.09-developer-interface.md) |
| Contracts and laws | The claim | [SQ.02](SQ.02-contracts-and-capture.md) |
| Planned support for rules known at run time | One line naming the interpreter | [SQ.14](SQ.14-rules-as-data.md) |

The current checks share a reader and a prover. Each verdict has the scope defined below.

## What a proof means

`proved` means: for every allowed input, the function returns, and its result satisfies the
claim. A law returns `true`. "Returns" covers every function that the claim can reach, whether or
not the proof needed it.

There is one exception. A function whose name ends in `!`, or that has a `@raises`, raises on purpose.
Such an exception does not count against it ([SQ.09](SQ.09-developer-interface.md), SQ09-R15). Running
forever still does.

A proof is about the compiled code that was checked, and it has limits:

- Memory, stack and VM limits are ignored. One of them is the number of steps that PCRE takes for a regular expression, but only for
  expressions that need a text of about 100,000 characters to get there ([SQ.03](SQ.03-program-meaning.md), SQ03-R48).
- Callers must respect the `@spec` and `@requires`. Elixir does not enforce either.
- The parts listed under "Trusted parts" in [SQ.06](SQ.06-soundness-gates-and-trust.md) are
  assumed to be correct.

## Verdicts

| Verdict | Meaning | Must show |
|---------|---------|-----------|
| `proved` | Holds for every allowed input, and every engine answer has a checked proof | Once for each report: the versions of the engine and the checker |
| `proved_if` | Holds if the listed assumptions hold | Each assumption |
| `proved_if_returns` | Holds whenever the call returns. It may also not return | The sites, the unknown parts among them, and each assumption |
| `refuted` | An allowed input fails on the real VM | The input, ready to paste |
| `unknown` | No answer | The kind of reason, and the case that is open |
| `aborted` | The check did not finish | What stopped it |

An `unknown` has one of these kinds:

| Kind | Meaning |
|------|---------|
| `open` | The engine did not close a case |
| `budget` | The counted budget ran out, while reading or while proving |
| `never_returns` | No allowed input returns, so the claim says nothing |
| `callee_requires` | A call may break the `@requires` of what it calls |
| `empty_requires` | No input passes, or the assumptions contradict each other |
| `refuted_assumption` | A proof was found, but it takes something for granted that failed for a real input |
| `not_checkable` | The `@spec` to be proved has a part that Sequent cannot read in full |
| `wrong_example` | The function does not accept its own `@example` |
| `unsupported` | The module cannot be read, or a contract or a law uses something that is not pure |
| `stale_hint` | A stored hint no longer fits the code, [SQ.10](SQ.10-model-assisted-hints.md) |

That a call may not end is not a kind. It is a site, "it may run forever", in the list below the answer.

An `aborted` has one of these kinds. The first three belong to one claim, and the others end the whole run:

| Kind | Meaning |
|------|---------|
| `guard` | The time guard fired. On a machine with less to do there may be an answer |
| `engine` | The engine crashed or gave a reply that makes no sense, or the checker rejected a proof |
| `setup` | An engine is missing or is not the pinned build, or this Elixir, Erlang/OTP or system is not supported |
| `usage` | The question makes no sense: an unknown option, revision or name, or a mistake in `.sequent.exs` |
| `compile` | The project or its earlier version does not compile |
| `deps_changed` | The two versions have other packages, [SQ.13](SQ.13-same-behaviour.md) |
| `internal` | Sequent itself failed. That says nothing about the code |

`estimated` joins the list with [SQ.11](SQ.11-statistical-estimates.md).

## Requirements

- **SQ01-R1** `refuted` is reported only after the input has failed on the VM. An example from
  the engine is never enough.
- **SQ01-R2** Every `unknown` and every `aborted` has one kind from the lists above.
- **SQ01-R3** The result for several checks is its weakest part, and it lists the parts. From
  strongest to weakest: `proved`, `proved_if`, `proved_if_returns`, `unknown`, `aborted`,
  `refuted`. An answer that needs assumptions and may also not return is `proved_if_returns`,
  with the assumptions listed.
- **SQ01-R4** Nothing is promoted. Tests that passed stay evidence inside an `unknown`.
- **SQ01-R5** The tool never prints "verified", "safe", "guaranteed" or a score.
- **SQ01-R6** A missing engine, or one of another version, gives `aborted`. A cached answer does
  not hide that when `--fresh` is given.
- **SQ01-R7** Every answer names the unknown parts that the claim can reach, those with the most places first. Which of them
  stands in the way is not said, because the engine does not know either.
- **SQ01-R8** A call that is not followed may raise and may run forever. Both count as "does not
  return", so `proved` never depends on an assumption that something ends.
- **SQ01-R9** The package has no runtime dependencies, no application callback and no runtime
  configuration. No process starts unless a check is running.
- **SQ01-R10** Elixir 1.18 and OTP 27 are the oldest supported versions, on macOS and Linux. On
  anything else the tool stops with `aborted`, kind `setup`, and says what is supported.
- **SQ01-R11** The files in the Hex package must compile in production without a checkout of this repository,
  its development dependencies or its documentation sources.
- **SQ01-R12** The coverage check must fail below 90% and produce a report that CI can send to
  Codecov. Exclude test support and commands tested in separate VMs. The local check needs no upload.
  Run Dialyzer on the library even when CI sets `MIX_ENV=test`. Only the test suite should
  exercise the deliberately invalid typespecs in `test/support`.
- **SQ01-R13** `mix release --dry-run` must preview a release without changing tracked files, commits
  or tags. The first stable release preserves the existing changelog and drops the development suffix.
  Later stable releases use GitOps and Conventional Commits. A release must start from a clean checkout
  and only create a local commit and an annotated `vVERSION` tag. The maintainer controls publication.
- **SQ01-R14** Hex and HexDocs link to the project's source, issues and changelog. Source links
  use `main` for unnumbered development builds and the matching version tag for releases. HexDocs must
  omit the `Sequent.Test` fixtures even when built with `MIX_ENV=test`.
- **SQ01-R15** The publish workflow requires the exact `vVERSION` tag for a stable Mix version
  or a numbered development release under SQ01-R19. Reject other suffixes and build metadata.
  Run the release checks before publishing the archive and docs. Only the publish step needs
  the Hex API key.
- **SQ01-R16** The README badges for cvc5 and Ethos must show the versions that setup
  verifies and link to those releases.
- **SQ01-R17** The Hex archive must include `usage-rules.md` at its root. HexDocs must
  publish the same file. The examples must run with the pinned tools.
- **SQ01-R18** Stable release creation and the stable publication tag check both require
  the comparative review in [SQ.12](SQ.12-benchmarks-and-conformance.md#release-comparison).
  A missing, stale or unsuccessful review stops the release before a write.
  A dry run still previews the version without granting approval.
- **SQ01-R19** Before the first stable release, `mix release --dev` changes `X.Y.Z-dev`
  to `X.Y.Z-dev.1` and increments the positive number on subsequent development releases.
  Keep the pre-release notice, pin installation examples and notebooks to the exact version,
  date the release notes and preserve earlier entries. These builds allow testing before
  the comparison is complete. They do not satisfy SQ01-R18. The usual release checks still run.

## Scope

### In scope for 0.1

- Every function in a compiled module with debug information, private ones too.
- Known in full: integers, booleans, atoms, lists, tuples, maps and structs, and any mixture of
  them behind `term()`.
- Known in part: binaries. Literals, length and "same binary" are known. The single bytes are
  not, so a pattern on bytes may match or not.
- Carried but not opened: floats, bitstrings, hashes, function values, process ids. "Same input, same
  answer" holds for them.
- Of a regular expression in the code: how its result looks, and that it returns if one way through the text is enough. Not which texts match.
- The first four uses in the table above. Rules as data follow after 0.1.

### Out of scope

| Need | Use instead |
|------|-------------|
| Process interleavings and GenServer clients | [Lynx](https://github.com/josevalim/lynx), within its model and stated bounds |
| ETS and external effects | Integration tests and a model of the relevant operations |
| Cedar policy equivalence | [Cedar symbolic analysis](https://github.com/cedar-policy/cedar/tree/main/cedar-policy-symcc) |
| Models of protocols and state transitions | [Maude](https://maude.cs.illinois.edu) |
| Floats, which texts a regular expression matches, Unicode text | Property tests |
| Native code, ports, NIFs | A tool for that language |
| Contracts checked while the program runs | [Bond](https://hex.pm/packages/bond) |
| Randomised protocols | PRISM, Storm, umaudemc |
| Windows | Not in 0.1 |

A function that uses one of these can still be checked. Its unknown parts are named in the
answer. A claim *about* such a part, such as the result of a float formula, stays `unknown`.

### Where it helps and where it does not

It is meant for a few critical modules: money, permissions, sign-off, readers of outside data,
rule engines. In a random sample of 192 bug fixes, a contract could have
caught about 7 in 100, and 78 in 100 were out of reach
([R.08](../research/R.08-where-it-helps.md)). The guide says so on its first page.

## Design rules

1. A wrong `proved` is the worst possible defect. It blocks any release.
2. The tool finds the proof. If a user must write one, a feature is missing.
3. Same inputs, same answer. Budgets are counted, not timed.
4. Contracts cost nothing in production.
5. Sequent is a development tool. Rules as data are the one exception: a separate entry point
   for programs that ask for it.
6. It is useful before anything is written. A new user gets answers from
   `mix sequent --against main` on the first day.
7. An unknown part may cost a proof. It may never create one.

## Data flow

```mermaid
flowchart TD
    S["Current build"] --> R["Read compiled Elixir"]
    O["Earlier build for comparisons"] --> R
    R --> K{"Cached answer?"}
    K -->|Yes| V["Report the answer"]
    K -->|No| X["Try eligible calls on the VM"]
    X -->|Failure| V
    X -->|No failure| E["Evaluate symbolic inputs"]
    E --> P["Build solver questions"]
    P --> C["Check proofs for closed cases"]
    C --> G["Resolve assumptions"]
    G --> V
```

## Module map

Start with `Sequent` for the contract syntax and `Mix.Tasks.Sequent` for command-line options.
To follow a claim through a check, start at `Sequent.Check` and follow the relevant path below.

### Contracts and project files

| Module | Responsibility | Spec |
|--------|----------------|------|
| `Sequent`, `Sequent.Contract`, `Sequent.Contract.Attribute` | Capture contracts and laws in debug information | SQ.02 |
| `Sequent.Reader` | Read definitions, specs and types from a BEAM file | SQ.02 |
| `Sequent.Twin` | Build an in-memory copy that exposes private functions and contracts for trials | SQ.02 |
| `Sequent.Project`, `Sequent.Current` | Locate builds and open the current program for a check | SQ.08, SQ.09 |
| `Sequent.Settings`, `Sequent.Modelled` | Read project settings and compare functions with their models | SQ.02, SQ.09 |
| `Sequent.Program` | Share compiled code for one or two revisions across workers | SQ.03, SQ.13 |

### Evaluation

| Module | Responsibility | Spec |
|--------|----------------|------|
| `Sequent.Library`, `Sequent.Returning` | List known primitives, effects, pure functions and calls known to return | SQ.03, SQ.04 |
| `Sequent.Purity`, `.Passed`, `Sequent.Calls` | Trace calls and decide whether a function and its callbacks can run in a trial | SQ.03 |
| `Sequent.Eval`, `.Pattern`, `.Bits`, `.Call`, `.Try` | Evaluate compiled expressions on symbolic arguments | SQ.03 |
| `Sequent.Eval.ConstantFolding` | Evaluate allowlisted library calls on literal arguments | SQ.03 |
| `Sequent.Eval.Handed` | Check preconditions inside callbacks that escape the evaluator | SQ.06 |
| `Sequent.Protocols` | Follow dispatch to known protocol implementations | SQ.03 |
| `Sequent.Primitives`, `.Lists`, `.Maps`, `.Ranges`, `.Sets` | Model VM and library operations | SQ.03 |
| `Sequent.Primitives.Walks` | Model one element of a collection during traversal | SQ.04 |
| `Sequent.Primitives.Neutral`, `Sequent.Primitives.Products` | Account for compiler simplifications and relationships between products | SQ.03 |
| `Sequent.Primitives.Patterns`, `Sequent.Primitives.Steps` | Model regex results and recognise bounded matching | SQ.03, SQ.04 |
| `Sequent.Models` | Expand list operations one step for induction | SQ.05 |
| `Sequent.Types`, `.Form`, `.Member`, `.Generic` | Interpret typespecs as assumptions, proof goals and tests of concrete values | SQ.04 |
| `Sequent.Term`, `Sequent.Value`, `Sequent.State` | Represent symbolic expressions, known values and evaluation state | SQ.04 |
| `Sequent.Problem` | Select reachable facts and write the solver question | SQ.04 |

### Trials and proofs

| Module | Responsibility | Spec |
|--------|----------------|------|
| `Sequent.Check`, `Sequent.Sweep` | Coordinate explicit contracts and automatic checks | SQ.09 |
| `Sequent.Claim`, `Sequent.Answer` | Check one claim and record the verdict and assumptions | SQ.01, SQ.05 |
| `Sequent.Trial`, `Sequent.Generate`, `Sequent.Shapes` | Generate inputs, run trials and shrink failing examples | SQ.05 |
| `Sequent.Runner`, `Sequent.Size` | Limit the work and memory of a trial | SQ.05 |
| `Sequent.Peer`, `.Keeper`, `.Standby` | Run project code in a second VM, replace a stalled VM and prepare the next one | SQ.05, SQ.13 |
| `Sequent.Goal`, `Sequent.Laws` | Build goals and resolve dependencies between laws and postconditions | SQ.05, SQ.06 |
| `Sequent.Induction`, `Sequent.Short` | Try induction and bounded proofs about short lists | SQ.05 |
| `Sequent.Facts`, `.Search` | Discover candidate equations and prove them before use | SQ.05 |
| `Sequent.Specs`, `Sequent.Termination`, `.Measure` | Check assumptions about return types and termination | SQ.06 |
| `Sequent.Engine`, `.Session`, `.Command`, `.Pinned`, `.Setup` | Manage solver sessions, external programs and pinned releases | SQ.07 |
| `Sequent.Engine.Reply`, `Sequent.Candidate` | Decode solver values and construct inputs for real calls | SQ.05, SQ.07 |
| `Sequent.Engine.Crew` | Assign independent questions to idle workers | SQ.07 |
| `Sequent.Engine.Certificate` | Generate a proof with cvc5, scan the commands and check it with Ethos | SQ.07 |

### Incremental checks and reports

| Module | Responsibility | Spec |
|--------|----------------|------|
| `Sequent.Store`, `Sequent.Index`, `Sequent.Cache` | Store answers, track dependencies and decide which checks to repeat | SQ.08 |
| `Sequent.Cache.Counterexamples` | Retry failing inputs after an edit | SQ.08 |
| `Sequent.Reads`, `Sequent.Rows` | Record dependencies and compute digests of individual definitions | SQ.08 |
| `Sequent.Results`, `.Shape`, `Sequent.Unhandled` | Match possible return values against caller clauses | SQ.09 |
| `Sequent.Errors` | Identify exceptions at potential failure sites | SQ.09 |
| `Sequent.Command`, `Sequent.Command.Options`, `Sequent.Watch` | Run checks, select exit codes and respond to file changes | SQ.09 |
| `Sequent.Report`, `Sequent.Message`, `Sequent.Explanation` | Present verdicts and explain unresolved claims | SQ.09 |
| `Sequent.Report.JSON` | Write one JSON object per event and a summary for the run | SQ.09 |
| `Sequent.ClaimSet` | Compare selected claims, declarations and pinned reference modules with the reviewed digest | SQ.09 |
| `Sequent.ExUnit` | Turn claims into tests | SQ.09 |
| `Mix.Tasks.Sequent`, `Mix.Tasks.Sequent.Setup` | Expose the checker and installer through Mix | SQ.09, SQ.07 |

### Revision comparison

| Module | Responsibility | Spec |
|--------|----------------|------|
| `Sequent.Revision`, `Sequent.Identity` | Compile a Git revision and identify functions by content | SQ.13 |
| `Sequent.Against`, `.Changes`, `.Comparison`, `.Helpers`, `.Callers`, `.Trials` | Compare edited functions, their helpers and callers across revisions | SQ.13 |
| `Sequent.Against.IndirectCalls` | Track changes to callbacks, protocol implementations and dynamic calls | SQ.13 |
| `Sequent.Against.Loops`, `Sequent.Against.Edits`, `Sequent.Longhand` | Compare rewritten loops, isolate changed expressions and expand shorthand calls | SQ.13 |

The proposed `Sequent.Rules` entry point belongs to [SQ.14](SQ.14-rules-as-data.md) and is planned after 0.1.

## Success metrics

| Metric | Target |
|--------|--------|
| Known false laws proved | 0, always |
| Real changes called `same` | 0, always |
| Functions the reader gives up on | under 1% of the reading set |
| Commits with up to 12 edited functions, on public libraries that were not used for tuning | in half of them, at least half of the functions are `same`. Today it is far from that ([R.17](../research/R.17-comparing-versions-held-out.md)) |
| True claims in the claim set proved at 0.1 | at least 25 of 30 |
| From saving an edit to final verdicts for every claim it affects, certificates included | median under 200 ms on the benchmark machine |

[SQ.12](SQ.12-benchmarks-and-conformance.md) defines the sets.

## Testing strategy

| Test | Verifies | Where | Covers |
|------|----------|-------|--------|
| SQ01-T1 | An engine that invents an example never causes `refuted` | `candidate_test.exs` `against/conditions_test.exs` | R1 |
| SQ01-T2 | One claim for each kind of `unknown` and `aborted` | `answers_test.exs` | R2 |
| SQ01-T3 | Every pair of verdicts combines to the weaker one, and keeps the assumptions | `answer_test.exs` `report_test.exs` | R3 R4 |
| SQ01-T4 | The forbidden words appear in no message | `answers_test.exs` | R5 |
| SQ01-T5 | Each command without a solver, also after a run that had one: nothing is claimed. An answer that was kept does not count with `--fresh` | `surroundings_test.exs` `command_test.exs` | R6 |
| SQ01-T6 | A function with several unknown parts names each, those with the most places first | `answer_test.exs` `parts_test.exs` | R7 |
| SQ01-T7 | A function that calls one that loops is never `proved` | `loops_test.exs` | R8 |
| SQ01-T8 | The built package lists no runtime dependency and no application module | `package_test.exs` | R9 |
| SQ01-T9 | The version check refuses an old Elixir, an old OTP and an unknown system | `command_test.exs` `engine/setup_test.exs` | R10 |
| SQ01-T10 | Compile the package file list in an empty directory with `MIX_ENV=prod` | `package_test.exs` | R11 |
| SQ01-T11 | Check the coverage threshold, produce a Cobertura report and analyse the library with Dialyzer in CI | `package_test.exs` `ci.yml` | R12 |
| SQ01-T12 | Preview a release, reject a dirty checkout and check the first release and a later patch in a temporary Git repository | `release_test.exs` | R13 |
| SQ01-T13 | Check the Hex links, the source revision and which modules ExDoc includes | `package_test.exs` | R14 |
| SQ01-T14 | Reject unnumbered, unsupported and mismatched tags before the publication step | `release_test.exs` `publish.yml` | R15 |
| SQ01-T15 | Compare the badges and release links with the pinned tool versions | `package_test.exs` | R16 |
| SQ01-T16 | Check the packaged usage rules and run their examples | `package_test.exs` `guides_test.exs` | R17 |
| SQ01-T17 | Refuse a missing or outdated comparison before stable tagging, including with automatic confirmation. Check it again before publication | `release_test.exs` | R18 |
| SQ01-T18 | Preview and tag numbered development builds, check exact pins and require review for promotion to stable | `release_test.exs` | R13 R15 R18 R19 |

## Sources

- [R.01](../research/R.01-feasibility-on-real-code.md),
  [R.06](../research/R.06-why-a-new-library.md),
  [R.08](../research/R.08-where-it-helps.md),
  [R.09](../research/R.09-open-world-reading.md),
  [R.22](../research/R.22-verification-for-elixir-agents.md)
