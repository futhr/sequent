---
sequent:
  id: "SQ.01"
  title: "Scope and verdicts"
  domain: core
  status: implemented
  priority: critical
  created: "2026-12-25"
  updated: "2026-12-27"
  tags: ["scope", "verdicts", "claims"]
  depends_on: ["R.01", "R.06", "R.08", "R.09"]
---

# SQ.01 - Scope and verdicts

## Overview

Sequent answers questions about Elixir functions. An answer is `proved`, `refuted` with a
failing input, or `unknown` with a reason. This spec says what each answer means, what is in
scope, and which words the tool may use. Every other spec depends on it.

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

## Five ways to use it

| Use | What a developer writes | Spec |
|-----|-------------------------|------|
| Same behaviour as before | Nothing | [SQ.13](SQ.13-same-behaviour.md) |
| Never raises, keeps its `@spec` | Nothing | [SQ.09](SQ.09-developer-interface.md) |
| The caller handles every answer | Nothing | [SQ.09](SQ.09-developer-interface.md) |
| Contracts and laws | The claim | [SQ.02](SQ.02-contracts-and-capture.md) |
| Questions about rules known at run time | One line naming the interpreter | [SQ.14](SQ.14-rules-as-data.md) |

They share one reader, one prover and one meaning of `proved`.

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
| Processes, messages, GenServer, ETS | [Lynx](https://github.com/josevalim/lynx) |
| Designs and protocols, searched up to a bound | [Maude](https://maude.cs.illinois.edu) |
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
flowchart LR
    S[Source] -->|mix compile| B[BEAM files with debug info]
    O[Earlier version] -->|git archive, mix compile| B2[Its BEAM files]
    B --> R[Reader SQ.02]
    B2 --> R
    R --> E[Evaluator SQ.03]
    E --> P[Problem SQ.04]
    P --> K{Key known? SQ.08}
    K -->|yes| V[Verdict]
    K -->|no| X[Runs on the VM SQ.05]
    X -->|an input fails| V
    X --> Q[cvc5 closes the cases SQ.05, SQ.07]
    Q --> C[Certificates SQ.07]
    C --> G[Gates SQ.06]
    G --> V
```

## Module map

| Module | Purpose | Spec |
|--------|---------|------|
| `Sequent` | `use Sequent`, and the functions behind the Mix task | SQ.02, SQ.09 |
| `Sequent.Contract`, `.Attribute` | `@requires`, `@ensures`, `@trusted`, `law`, `defghost`: writing them down and finding them again | SQ.02 |
| `Sequent.Reader` | Definitions, specs and types from a BEAM file | SQ.02 |
| `Sequent.Twin` | The in-memory module in which contracts and private functions run | SQ.02 |
| `Sequent.Library` | The allowed lists: pure functions, primitives, known effects | SQ.03 |
| `Sequent.Returning` | Library functions that are known to return | SQ.04 |
| `Sequent.Purity`, `.Passed` | Whether a function can reach an effect, and whether that depends on a function it is given | SQ.03 |
| `Sequent.Calls` | What a function calls | SQ.03 |
| `Sequent.Program` | The code of one or two versions, shared by all workers | SQ.03, SQ.13 |
| `Sequent.Eval`, `.Pattern`, `.Bits`, `.Call`, `.Try` | From Elixir's compiled form to values, step by step | SQ.03 |
| `Sequent.Eval.Handed` | Functions that are handed to code that is not read | SQ.06 |
| `Sequent.Protocols` | A protocol of the project, read as a function with one clause for each implementation | SQ.03 |
| `Sequent.Primitives`, `.Lists`, `.Maps`, `.Ranges`, `.Sets` | Models of Erlang's built-in and library functions | SQ.03 |
| `Sequent.Primitives.Walks` | What a library function that goes through a collection does with one element | SQ.04 |
| `Sequent.Primitives.Neutral` | Sums with a zero and divisions by one, which the compiler may leave out | SQ.03 |
| `Sequent.Models` | One step of library functions that go through a list, for proofs by induction | SQ.05 |
| `Sequent.Types`, `.Form`, `.Member` | A `@spec` as an assumption, as a goal, and as a test of a real value | SQ.04 |
| `Sequent.Types.Generic` | A general `@spec`, read for the types at hand | SQ.04 |
| `Sequent.Specs` | When a `@spec` may be believed | SQ.06 |
| `Sequent.Term` | The terms that a question is made of | SQ.04 |
| `Sequent.Value` | A term, and what is already known about it | SQ.04 |
| `Sequent.State` | What one check has collected so far | SQ.04 |
| `Sequent.Problem` | Selects what a goal needs, and writes the engine's text | SQ.04 |
| `Sequent.Generate`, `Sequent.Shapes` | Random inputs from a `@spec` or from what the code expects, and shrinking | SQ.05 |
| `Sequent.Runner` | Runs pure code within limits | SQ.05 |
| `Sequent.Size` | Whether a value is small, also when its parts are shared | SQ.05 |
| `Sequent.Goal` | A claim about all values of some variables, read for them or for smaller ones | SQ.05 |
| `Sequent.Induction` | The fixed list of inductions | SQ.05 |
| `Sequent.Short` | An open claim, tried for all short lists | SQ.05 |
| `Sequent.Facts`, `.Search` | Equations between functions: found by running them, proved, and said where they are of use | SQ.05 |
| `Sequent.Check` | One run of all claims of some modules, for the command and for tests | SQ.09 |
| `Sequent.Laws` | Answers what was written, and settles what the proofs lean on | SQ.05, SQ.06 |
| `Sequent.Termination`, `.Measure` | Which functions return, and the numbers that show it | SQ.06 |
| `Sequent.Engine`, `.Session`, `.Command`, `.Pinned`, `.Setup` | cvc5 and Ethos: sessions, versions, installation | SQ.07 |
| `Sequent.Engine.Crew` | Idle workers that help with a large function | SQ.07 |
| `Sequent.Engine.Certificate` | Has a proof written, scanned and checked | SQ.07 |
| `Sequent.Store`, `Sequent.Index`, `Sequent.Cache` | Answers of earlier runs: the file, what each module can reach, and what needs new ones | SQ.08 |
| `Sequent.Reads`, `Sequent.Rows` | What was read to find an answer, and a digest of each thing in a module that can be read | SQ.08 |
| `Sequent.Sweep` | Questions that need nothing written | SQ.09 |
| `Sequent.Results`, `Sequent.Unhandled` | What functions give back at first sight, and callers without a clause for it | SQ.09 |
| `Sequent.Modelled` | Functions that a project gives a model, and whether both agree | SQ.02 |
| `Sequent.Claim`, `Sequent.Answer`, `Sequent.Trial` | One question about one function, what came out, and its random runs, also of laws and contracts | SQ.01, SQ.05 |
| `Sequent.Command`, `Sequent.Report`, `Sequent.Message` | The Mix task's work, its output and its wording | SQ.09 |
| `Sequent.ExUnit` | Claims as ordinary tests | SQ.09 |
| `Mix.Tasks.Sequent`, `Mix.Tasks.Sequent.Setup` | Command line | SQ.09, SQ.07 |
| `Sequent.Identity` | Functions known by content | SQ.13 |
| `Sequent.Revision` | An earlier version from Git, compiled | SQ.13 |
| `Sequent.Against`, `.Changes`, `.Comparison`, `.Helpers`, `.Callers`, `.Trials` | Two versions side by side: what changed, one comparison, replaced helpers, callers, runs | SQ.13 |
| `Sequent.Against.IndirectCalls` | Changed functions that are called without being named | SQ.13 |
| `Sequent.Against.Loops`, `Sequent.Against.Edits`, `Sequent.Longhand` | Loops that were written in another way, the edited places of a function, short forms read as long ones | SQ.13 |
| `Sequent.Peer`, `.Keeper` | The second VM, in which the project's code runs, and a new one when that code has blocked it | SQ.13, SQ.05 |
| `Sequent.Rules` | Questions about rules known at run time | SQ.14 |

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

## Sources

- [R.01](../research/R.01-feasibility-on-real-code.md),
  [R.06](../research/R.06-why-a-new-library.md),
  [R.08](../research/R.08-where-it-helps.md),
  [R.09](../research/R.09-open-world-reading.md)
