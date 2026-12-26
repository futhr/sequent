---
sequent:
  id: "SQ.08"
  title: "Incremental checking and receipts"
  domain: tooling
  status: draft
  priority: high
  created: "2026-12-25"
  updated: "2026-12-26"
  tags: ["cache", "keys", "receipts", "speed"]
  depends_on: ["SQ.02", "SQ.04", "SQ.05", "SQ.07"]
---

# SQ.08 - Incremental checking and receipts

## Overview

Speed comes from two places: small fast proofs, and never repeating one. Answers are therefore kept
between runs, in two layers.

| Layer | What is kept | Key | Helps when |
|-------|--------------|-----|------------|
| Modules | All answers about one module | Everything that the module can reach | Nothing below the module changed |
| Questions | What the engine and the checker said to one question | The whole text of the question | The module changed, but not what this claim is about |

The second layer needs no trust. A question holds everything that its answer depends on, so an equal text has
an equal answer. The first layer saves reading the code and running it. It needs a rule for what
a module can reach, and that rule takes too much rather than too little.

```mermaid
flowchart TD
    B[Compiled modules] --> M{Key of the module known?}
    M -->|yes| A[Answers of the earlier run]
    M -->|no| R[Run and read the code]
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
| Every implementation of a protocol, unless it is for a struct of the project that is not reached | Nobody names them |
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
- **SQ08-R9** Only modules whose file changed are read again.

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

Receipts come with M7. The JSON output of [SQ.09](SQ.09-developer-interface.md) has the same
fields from M2 on.

### Limits and failing inputs

- **SQ08-R13** A limit that comes from the clock is no answer. "No proof" from the checker is kept only when it took under two
  seconds, which is far from any time limit.
- **SQ08-R14** The input with which a claim failed is kept, and tried first in the next run. It is only tried: it has to fit the
  `@spec`, pass `@requires` and fail again. Functions among the arguments are not kept, because they belong to the code that
  made them.

## Speed

| Situation | Target | Measured |
|-----------|--------|----------|
| Nothing changed | 300 ms for 500 functions, without starting Mix | 25 ms for 64 claims in three modules |
| One module edited, no claim touched | None | 0.5 s, and 2.7 s without kept answers. Most of it is running the functions 400 times |
| One edit, to final verdicts for all claims that it affects | median 200 ms | Not measured. This needs `--watch` |
| `--against`, per edited function | median 200 ms | 81 ms on the history set, 72 ms on the held-out one. One in ten took about 1 s |
| Slowest single claim | 1 s | Missed. A claim that stays open can take over 10 s, because facts are looked for |
| First run, 100 claims | 10 s | 2.3 s for 64 |

The machine is the one of [R.01](../research/R.01-feasibility-on-real-code.md). The claims are those of
[R.16](../research/R.16-claims-about-ordinary-code.md).

### Why a key for each module, and not for each claim

The first design had a key for each claim, made from the functions that this claim reaches. The prototype showed that this is
fast enough: 5,133 functions of `elixir` are read in 280 ms and hashed in 137 ms. But such a key has to
be right about every way in which one function can depend on another. A question shows that by itself. So the fine key is the text of
the question, and the coarse one only has to be careful.

## Testing strategy

| Test | Verifies | Covers |
|------|----------|--------|
| SQ08-T1 | Another question, option, package or version of Sequent needs new answers; so does one letter or another limit | R1 |
| SQ08-T2 | After each of a list of edits, the answers are those of a fresh run: a callee's callee, `&f/1`, a struct default, a type, a protocol | R2 R3 R6 R9 |
| SQ08-T3 | Moved lines, a comment and a renamed variable ask nothing new | R4 |
| SQ08-T4 | An `aborted` claim is tried again | R5 |
| SQ08-T5 | A deleted, a cut and a foreign file; two runs at the same time; answers that nobody needs | R7 |
| SQ08-T6 | `--fresh` gives the same report | R8 |
| SQ08-T7 | A limit that was reached counts in the second run as it did in the first | R13 |
| SQ08-T8 | A failing input from the last run is the first one that is tried | R14 |
| SQ08-T9 | Two receipts, from two folders and two systems, are equal byte for byte | R10 R12 |
| SQ08-T10 | `--check` accepts an honest receipt, and refuses one with a changed verdict | R11 |
| SQ08-T11 | Speed targets, in the benchmark job | R9 |

## Sources

- [R.03](../research/R.03-elixir-semantics-and-compiler-hooks.md)
