---
sequent:
  id: "SQ.08"
  title: "Incremental checking and receipts"
  domain: tooling
  status: accepted
  priority: high
  created: "2026-12-25"
  updated: "2026-12-27"
  tags: ["cache", "keys", "receipts", "speed"]
  depends_on: ["SQ.02", "SQ.04", "SQ.05", "SQ.07"]
---

# SQ.08 - Incremental checking and receipts

## Overview

Speed comes from two places: small fast proofs, and never repeating one. Answers are therefore kept
between runs, in three layers.

| Layer | What is kept | It is used again when | Helps when |
|-------|--------------|-----------------------|------------|
| Modules | All answers about one module | Everything that the module can reach is the same | Nothing below the module changed |
| Functions | What the sweep found out about one function | Everything that was read to find it out is the same | Something below the module changed, but not what this function needs |
| Questions | What the engine and the checker said to one question | The whole text of the question is the same | The function changed, but not what this question is about |

The last layer needs no trust. A question holds everything that its answer depends on, so an equal text has
an equal answer. The first two save reading the code and running it, and each needs a rule. The rule for modules is about
names, and takes too much rather than too little. The rule for functions is a list of what was really read.

```mermaid
flowchart TD
    B[Compiled modules] --> M{Key of the module known?}
    M -->|yes| A[Answers of the earlier run]
    M -->|no| F{All that was read for the function the same?}
    F -->|yes| A
    F -->|no| R[Run and read the code]
    R --> Q{Text of the question known?}
    Q -->|yes| E[What the engine said then]
    Q -->|no| C[cvc5, then Ethos]
    E --> N[New answers]
    C --> N
```

## The key of a module

| Part | Reason |
|------|--------|
| The compiled module, and every module of the project that it can reach | The code, contracts, laws, `@spec`s, types and struct defaults |
| Every implementation of a protocol, unless the protocol or the struct belongs to the project and is not reached | Nobody names them |
| The packages of the project | Their code is read as well |
| Elixir and OTP versions | The compiled form, and the library code |
| Sequent's own compiled modules | The evaluator, the models and the lists, also while Sequent itself is being changed |
| What was asked, with every option that can change an answer | For example `--strict`, or another list of files |
| For a comparison: both versions of all this, in one key for the whole comparison | [SQ.13](SQ.13-same-behaviour.md) judges a private function by its callers |

The questions are kept in a file that belongs to one engine, one checker, one set of proof rules and the modules of
Sequent that talk to them. Any other combination starts with an empty file. The counted limit is part of the
key of a question.

## Requirements

### Keys and cache

- **SQ08-R1** A kept answer is used only for an equal key. There is no "probably unchanged".
- **SQ08-R2** A module reaches every module of the project whose name stands anywhere in it: in the code, in a
  constant, in a `@spec` or in a type. So `&double/1` counts, and a name in a list that is never called counts too. A call of
  a module whose name is put together at run time is an unknown, and no answer depends on it.
- **SQ08-R3** What is reached goes through any number of modules. Modules that name each other reach the same.
- **SQ08-R4** Moving code, editing a comment or renaming a variable gives the module a new key, because the lines in the
  report change. But the questions stay the same, and none of them is asked again.
- **SQ08-R5** All verdicts are kept except `aborted`, which says nothing about the code.
- **SQ08-R6** An answer leans only on functions that its module can reach. So when a contract, a law or a
  `@spec` stops holding, every module whose answers used it has a new key.
- **SQ08-R7** The answers are in `_build/sequent/answers`. Deleting the file changes speed only. A damaged or foreign file
  counts as none. Two runs at the same time lose nothing: each adds what the other one wrote. What no run
  needed fifty times in a row is dropped.
- **SQ08-R8** `mix sequent --fresh` uses no kept answer and keeps none. Release checks use it.
  Force a project compile for a fresh run or a reviewed check. A standalone command must
  notice a changed Elixir source even when the file size and modification time stay the
  same, including after another task ran `mix compile` in the same VM. An unchanged
  build can still use incremental compilation. Watch mode handles
  edits during a session as specified in [SQ.09](SQ.09-developer-interface.md#watching).
- **SQ08-R9** Only modules whose compiled code changed are read again. What was found out by reading them is thrown away
  when Sequent itself changes.

### Receipts

`mix sequent --receipt FILE` writes one JSON document that another person can check:

| Field | Content |
|-------|---------|
| `claim` | Module, function, contract text |
| `verdict`, `kind`, `assumptions` | From SQ.01 |
| `key` | The key above, with each part listed |
| `modules`, `environment` | Digest of every module the claim can reach, and the Mix environment |
| `engine`, `checker` | Name and exact version, and whether a local copy was used |
| `strategy`, `steps` | How it was found, and the count |
| `runs` | Number of inputs, how many returned, seed |

- **SQ08-R10** A receipt has no timestamps, machine names, user names or absolute paths. Two runs with
  the same inputs write the same bytes on any supported system. The text of proofs, and the step
  count of a case that ran out of budget, are left out because they can differ.
- **SQ08-R11** `mix sequent --check FILE` runs the claims again, without the cache, and compares.
- **SQ08-R12** A receipt is not signed. Signing belongs to the release process of the project that uses
  it.

Receipts come with M7. Until then the JSON output of [SQ.09](SQ.09-developer-interface.md) says what was found and with what, but not
the key of each claim.

### Limits and failing inputs

- **SQ08-R13** A limit that comes from the clock is no answer, and a program that fails is none either. When one of these had a say while an
  answer was looked for, the answer is kept only if it is a proof or a failure on the VM, because these stand by themselves.
- **SQ08-R14** The input with which a claim failed is kept, and tried first in the next run. It is only tried: it has to fit the
  `@spec`, pass `@requires` and fail again. Functions among the arguments are not kept, because they belong to the code that
  made them. It is not counted among the inputs of the report, because a run without kept answers would say another number.

### Functions that did not change

- **SQ08-R15** While the sweep looks at a function, it notes everything that it reads: the clauses of each function, each `@spec`,
  type and contract, and also each thing that it looked for and did not find. The answer is used again only when all of that is
  the same.
- **SQ08-R16** Two functions are the same when they differ only in the lines they stand on. The lines in a kept answer are then
  corrected. If it is not clear which line became which, for example because two were joined, the function is looked at again.
- **SQ08-R17** Some functions run although no code names them: implementations of protocols, `message/1` of an exception,
  `compare/2` of a struct. If the code was run for an answer, those that it could have met belong to what was read.
- **SQ08-R18** What a call means whose module is only known at run time can depend on any module of the project. Then nothing in the
  project may have changed, or, if the name of the function is known, no public function with that name.

## Speed

| Situation | Target | Measured |
|-----------|--------|----------|
| Nothing changed | 300 ms for 500 functions, without starting Mix | 25 ms for 64 claims in three modules |
| Nothing changed, as `--watch` sees it | None | 25 ms for 114 functions of `mint` |
| One edit, to final verdicts for all claims that it affects | median 200 ms | Missed. `jason`: median 0.9 s, slowest 2.4 s. `mint`: median 2.7 s, slowest 11.8 s |
| `--against`, per edited function | median 200 ms | About 120 ms on the history set. 236 ms on the held-out one, on a busy machine, which misses it. One in ten takes more than 1.2 s |
| Slowest single claim | 1 s | Missed. A claim that stays open can take over 10 s, because facts are looked for |
| First run, 100 claims | 10 s | 2.3 s for 64 |

The machine is the one of [R.01](../research/R.01-feasibility-on-real-code.md). The claims are those of
[R.16](../research/R.16-claims-about-ordinary-code.md).

The edits are the last 16 commits of each library that change its code, replayed with `mix sequent --watch --sweep` running
(`bench/watch.exs`). The time runs from the moment a file is saved, so it includes noticing the change and compiling it. The run
starts without any kept answers. Other programs kept the machine busy at the time, so these are not best cases.

### Where the time of an edit goes

Little of it is overhead. When nothing has to be asked again, a round of the sweep takes 25 ms for `mint`. A small edit there
touches two to six functions. The largest of them accounts for almost all the time. It needs
200 questions, because it has that many places at which something could go wrong. Workers that have nothing else to do help with
these questions (SQ07-R24), which brought that function from 16 s to 3.5 s. The rest is a matter of asking fewer questions, not of keeping
more answers.

### Why notes, and not a key made in advance

The first design had a key for each claim, made from the functions that it reaches. Such a key has to be right about every
way in which one function can depend on another, before anything is known about the claim. That is a second reader of the language, and
each mistake in it is a wrong answer.

Notes are taken where the reading happens. All access to the code goes through one module, `Sequent.Program`, and it cannot give
something out without noting it. What remains are functions that run without being named (SQ08-R17), and that list is short. To
check the rule, 21 commits of `jason` and `mint` were replayed, each with and without kept answers. All 2,114 answers were
the same.

For claims that are written down, this layer keeps only which functions return and which keep their `@spec`. Laws and contracts lean
on each other, and the notes do not cover that yet.

## Testing strategy

| Test | Verifies | Where | Covers |
|------|----------|-------|--------|
| SQ08-T1 | Another question, option, package or version of Sequent needs new answers; so does one letter or another limit | `cache_test.exs` `store_test.exs` | R1 |
| SQ08-T2 | After each of a list of edits, the answers are those of a fresh run: a callee's callee, `&f/1`, a struct default, a type, a protocol | `cache_test.exs` | R2 R3 R6 R9 |
| SQ08-T3 | Moved lines, a comment and a renamed variable ask nothing new | `store_test.exs` | R4 |
| SQ08-T4 | An `aborted` claim is tried again | `cache_test.exs` | R5 |
| SQ08-T5 | A deleted, a cut and a foreign file; two runs at the same time; answers that nobody needs | `store_test.exs` | R7 |
| SQ08-T6 | Reuse an unchanged build and check a same-size edit with a preserved timestamp, with and without `--fresh` | `command_test.exs` `surroundings_test.exs` | R8 |
| SQ08-T7 | A limit that was reached counts in the second run as it did in the first | `store_test.exs` | R13 |
| SQ08-T8 | A failing input from the last run is the first one that is tried | `cache/counterexamples_test.exs` | R14 |
| SQ08-T9 | Two receipts, from two folders and two systems, are equal byte for byte | not built, M7 | R10 R12 |
| SQ08-T10 | `--check` accepts an honest receipt, and refuses one with a changed verdict | not built, M7 | R11 |
| SQ08-T11 | Times of the watch mode for real libraries. This is run by hand. The target of 200 ms is not reached yet ([SQ.08](#speed)) | `bench/watch.exs` | R9 |
| SQ08-T12 | After each of a list of edits, exactly the functions that it touches are looked at again, and all answers are those of a fresh run: moved lines, joined lines, a callee, a `@spec` that is needed and one that is not, a type, a protocol, the text of an exception | `cache/function_test.exs` | R15 R16 R17 |
| SQ08-T13 | A function has the same digest after it moved, and another one after each change of its code, `@spec`, type or visibility | `rows_test.exs` | R16 |
| SQ08-T14 | A module that is only known at run time: a new function with the name that is called counts, and one with another name does not | `cache/function_test.exs` `cache_test.exs` | R18 |

## Sources

- [R.03](../research/R.03-elixir-semantics-and-compiler-hooks.md)
