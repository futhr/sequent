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

Speed comes from two places: small fast proofs, and never repeating one. Each claim has a key
built from everything that can change its answer. Same key, same answer.

## The key

| Part | Reason |
|------|--------|
| The claim and its `@spec` | It is what is proved |
| Every function the claim can reach, without positions or comments | Its meaning |
| Contracts and laws used in place of a body, with their own keys | Same |
| Struct definitions and types reached | Same |
| Sequent's version, and a digest of its own compiled modules | The evaluator, the models and the lists, also while Sequent itself is being changed |
| Engine and checker, exact versions, options, seed, and the defaults of SQ.05 and SQ.07 | The search |
| Elixir and OTP versions | The compiled form, and the library code |
| Accepted hints | [SQ.10](SQ.10-model-assisted-hints.md) |
| For a comparison: both versions of all this, and which functions are the same in both | [SQ.13](SQ.13-same-behaviour.md) |
| For rules: the rules themselves | [SQ.14](SQ.14-rules-as-data.md) |

## Requirements

### Keys and cache

- **SQ08-R1** A cached answer is used only for an equal key. There is no "probably unchanged".
- **SQ08-R2** The functions that a claim can reach come from the evaluator, never from a second search
  through the code. They include functions passed by name, such as `&double/1`.
- **SQ08-R3** Functions that call each other share one part of the key, and callees are hashed first.
  The cost grows with the size of the program and not with its square.
- **SQ08-R4** Renaming a function, editing a comment or moving code does not change the key of an
  unrelated claim.
- **SQ08-R5** All verdicts are cached except `aborted`. A `refuted` input is stored and is tried first
  the next time.
- **SQ08-R6** An answer stores the contracts, laws and `@spec` checks that it used. It is reported as
  `proved` only while each of them is `proved` under its own current key. If one is `@trusted` or
  `unknown`, the result is `proved_if`. If one is `refuted`, the claim is checked again without
  it.
- **SQ08-R7** The cache lives under `_build`. Deleting it changes speed only. Damaged or unreadable
  entries are ignored and rebuilt.
- **SQ08-R8** `mix sequent --fresh` ignores the cache. Release checks use it.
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

## Speed targets

| Situation | Target | Measured in the prototypes |
|-----------|--------|----------------------------|
| Nothing changed, 500 functions | 300 ms, without starting Mix | 23 ms to read and hash 541 functions |
| One edit, to final verdicts for all claims it affects | median 200 ms | The parts: 45 ms for a law with random runs, 49 ms per case for proof and check |
| `--against`, per edited function | median 200 ms | 74 ms with Z3, plus 65 ms for a checked proof. One in ten took over 2 s, and two of 52 commits over 100 s |
| Slowest single claim | 1 s | 0.3 s for a proved law; an `unknown` can take longer |
| First run, 100 claims | 10 s | Not measured |

The machine is the one of [R.01](../research/R.01-feasibility-on-real-code.md). Hashing alone was
measured on three libraries that everyone has:

| Library | Functions | Read | Hash | Keys moved by editing its most-called function |
|---------|----------:|-----:|-----:|----------------------------------------------:|
| `ex_unit` | 541 | 18 ms | 5 ms | 29 |
| `mix` | 1,445 | 51 ms | 20 ms | 347 |
| `elixir` | 5,133 | 280 ms | 137 ms | 2,294 |

Reading takes most of the time, which is the reason for SQ08-R9.

## Testing strategy

| Test | Verifies | Covers |
|------|----------|--------|
| SQ08-T1 | Each row of the key table changes the key when it changes | R1 |
| SQ08-T2 | An edit of a callee's callee in another module is noticed, also behind `&f/1`, a struct default or a type | R2 R9 |
| SQ08-T3 | Two functions that call each other get the same keys, whichever is hashed first | R3 |
| SQ08-T4 | Comments, moves and unrelated edits change no key | R4 |
| SQ08-T5 | An `aborted` claim is tried again; a stored failing input is run first | R5 |
| SQ08-T6 | A callee's contract stops holding: every claim that used it changes | R6 |
| SQ08-T7 | A deleted, a cut and a foreign cache file | R7 |
| SQ08-T8 | `--fresh` gives the same verdicts and writes none from the cache | R8 |
| SQ08-T9 | Two receipts, from two folders and two systems, are equal byte for byte | R10 R12 |
| SQ08-T10 | `--check` accepts an honest receipt, and refuses one with a changed verdict | R11 |
| SQ08-T11 | Speed targets, in the benchmark job | R9 |

## Sources

- [R.03](../research/R.03-elixir-semantics-and-compiler-hooks.md)
