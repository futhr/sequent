---
sequent:
  id: "SQ.07"
  title: "Engines and confirmation"
  domain: prover
  status: implemented
  priority: critical
  created: "2026-12-25"
  updated: "2026-12-26"
  tags: ["cvc5", "ethos", "certificates", "ports"]
  depends_on: ["SQ.04", "SQ.05", "SQ.06", "R.04", "R.12"]
---

# SQ.07 - Engines and confirmation

## Overview

The engine is cvc5. It answers small questions, it is fast, and it is not trusted. For each case
that it closes, it writes a proof. A second program, Ethos, checks that proof against the problem
that Sequent wrote: each step must follow from the rules, and nothing may be assumed that the
problem does not say.

Both are separate programs that the VM starts through a port. Sequent has no native code of its own
and nothing to compile but Elixir. A version that ran cvc5 inside the VM was built and measured. It
saved half a millisecond per question, and one deeply nested formula killed the whole VM
([R.12](../research/R.12-separate-program-or-inside-the-vm.md)).

```mermaid
flowchart LR
    C[Case] --> S[cvc5 session]
    S -->|open| O[Case stays open]
    S -->|closed| P[cvc5, new process, safe mode: writes a proof]
    P --> N[Only the five known commands]
    N --> K[Ethos accepts it for this problem]
    K --> D[Case done]
```

## Requirements

### Programs

- **SQ07-R1** cvc5 and Ethos run as separate programs over ports. Neither is ever loaded into the VM.
- **SQ07-R2** The versions are fixed: cvc5 1.5.0 (git `2a078f0`) and Ethos 0.3.0. `Sequent.Engine.Pinned`
  holds the release file and the SHA-256 digest of each, for macOS and Linux on arm64 and x86-64.
- **SQ07-R3** `mix sequent.setup` downloads the two official release archives for this machine over
  HTTPS, with the VM's own client and its certificate checks. It compares the digest before it
  unpacks anything, and stores the programs in the user's cache folder. Nothing is downloaded at
  any other time.
- **SQ07-R4** `SEQUENT_CVC5` and `SEQUENT_ETHOS` point to local copies instead, and `SEQUENT_CACHE` to another
  cache folder. A local copy must be the same build: its digest is compared like that of a downloaded one,
  each time a run starts. Another build of the same version could give other answers.
- **SQ07-R5** The proof rules of cvc5 (CPC, BSD-3-Clause) are part of the package, in `priv/cpc`,
  without the folder of expert rules and with cvc5's own licence file next to them. A test compares
  them with the digest of the original files.
- **SQ07-R6** Each run starts by comparing both programs with their digests. If one is missing or is another build, the run ends with
  `aborted`, kind `setup`, before any claim is tried. `mix sequent.setup` also asks both a question with a known answer, because a
  program can be the right one and still not start on this machine.
- **SQ07-R7** A program gets an empty environment. Its files are in a private folder that is removed
  afterwards. It is started directly, never through a shell. It never gets a file name or an option made
  from user code.

### Sessions

- **SQ07-R8** The search uses long-lived cvc5 processes. Between two questions the session is reset, so
  an answer never depends on an earlier question. A question can bring its own counted limit, and the reset takes that back too.
- **SQ07-R9** Each question ends with a token that the engine echoes. A reply counts only when it carries
  the token of the question that is waiting. Anything else retires the session.
- **SQ07-R10** The counted limit decides whether a case is open. A wall-clock limit on each question
  only guards against a stuck engine.
- **SQ07-R11** A session is never used again after a timeout, a crash, a broken pipe or a reply that
  makes no sense. It is stopped and replaced. Its own question is `aborted`, and is not tried
  again. This includes an engine that ends while the question is still being written to it.
- **SQ07-R12** A question whose deadline has already passed is not sent.
- **SQ07-R13** Sessions run in parallel, up to half of the CPU cores. Neither their number nor the order
  of the claims changes a verdict.
- **SQ07-R14** Every random choice of the engine starts from its fixed default seed. A pinned build always has the same one, so the digest of
  the build in the key covers it.
- **SQ07-R15** No engine process outlives its run. On stop, a busy one is ended by its process id. If
  the VM itself is killed, the end of the pipe ends an idle engine, and the wall-clock limit ends a
  busy one.

### Certificates

- **SQ07-R16** A claim is `proved` only when every closed case that it depends on has a checked proof:
  its cases, its facts, the measures, and the conditions at calls.
- **SQ07-R17** The proof is written by a new cvc5 process in its safe mode, because that mode does not
  work in a long-lived session. It is written without declarations, as a proof *about* the
  problem file.
- **SQ07-R18** Ethos gets the same problem as its reference, written without the hints that only help the
  search. It accepts an assumption only if it is an assertion or a definition in that text, and it
  requires that the proof ends in `false`. So a correct proof of another problem is rejected, and the
  reference is the only text that has to be right.
- **SQ07-R19** Before Ethos runs, Sequent scans the proof. It may contain only `assume`, `assume-push`,
  `define`, `step` and `step-pop`. Another command could declare something or bring its own rules.
  This scan is our code and is on the trusted list.
- **SQ07-R20** The answer counts when the exit code is 0 and the whole output is the word `correct`. Anything
  else does not count, `incomplete` and warnings included.
- **SQ07-R21** A closed case without an accepted proof counts as open. When the checker rejects a proof, the answer is `aborted`, kind
  `engine`, unless another way leads to a proof. The message calls it a defect in Sequent or in the engine, and names the folder with
  the files that repeat it. Where cvc5 says itself that it has no proof for a step,
  there is no proof, and nothing is rejected.

### Finding examples

- **SQ07-R22** When a question stays open, the same session is asked for values with which it is open. It is asked at most five times
  for one question, because the parts of a value have to be asked for one after the other. The values are only arguments to try. Nothing
  that the engine says is reported unless a run of the real code confirms it. A second engine for this was considered and is not needed.

### Certificates that nobody needs

- **SQ07-R23** When a claim is looked at place by place, a certificate for a place is asked for only if the claim is proved in the
  end, or if it is `proved_if_returns` and the list of places is taken for complete. If one is missing, the place counts as open again.
  For an `unknown`, the engine alone says which places are left out. Nothing is claimed about them, and half of the time that such
  claims took went into certificates that nobody needed.

### Large functions

- **SQ07-R24** One function can need hundreds of questions. Workers that have nothing else to do then help with them, each with an
  engine of its own. Their answers are laid ready, and the worker that needs them goes through its questions one after the other as if it
  had asked each of them just then. So the result, and the count of what ran out of steps, are the same as without help.

### Second attempts

- **SQ07-R25** A question that uses up its counted limit is asked once more, with ten times the limit, by the program that writes the
  proof. So a success needs no further step. If this attempt finds that the question is open, it counts as open and not as too long. After
  one attempt in vain the other questions about the same function get none, because code that is too large for one question is mostly too
  large for the next. An attempt that is stopped by the clock counts as too long and not as `guard`: the counted limit of the first
  one was used up already.

## Defaults

| Setting | First value |
|---------|-------------|
| Wall-clock guard for a search question | 10 s |
| Wall-clock guard for writing a proof, and for checking it | 20 s each |
| Counted steps for a question, for a question about a fact, and for the second attempt | 200,000, 50,000 and 2,000,000 |
| Sessions | Half of the CPU cores, at least 1 |

## Evidence

| Check | Result |
|-------|--------|
| Closed answers of the first prototype with a proof that two checkers accepted | 474 of 474 |
| Answers `same` on real commits, checked by Ethos against the problem file | 140 of 140 accepted |
| The same with the last assertion replaced by `true` | 140 of 140 rejected |
| The same with the goal changed | 140 of 140 rejected |
| Commands that occurred in those 140 proofs | The five of SQ07-R19 |
| A proof that brings its own rules with `include` | Ethos accepts it, the scan rejects it |
| Same answers on macOS and Linux | 945 of 945 cases |
| Answers of five public libraries and of Elixir itself that were lost because there was no proof for a closed question | 0 of 3,220 |

A search question takes about 3 ms and writing a proof about 20 ms (medians). Checking it against
the problem takes 36 ms, and 245 ms at most. The figures are from
[R.04](../research/R.04-engine-choice.md), [R.10](../research/R.10-versions-and-rules.md) and
[R.12](../research/R.12-separate-program-or-inside-the-vm.md).

## Lean

Ethos checks each case. It does not check that the cases together make an induction, or that a
measure was used correctly. From M7 on, `mix sequent --confirm lean` will write the whole
argument as one Lean file. A missing Lean proof will be reported as "not confirmed" and will not
change `proved`. The requirements are written when M7 starts. In the first prototype, Lean rebuilt
34 of 39 proofs.

## Error handling

| Failure | Response |
|---------|----------|
| Program missing or wrong version | `aborted`, kind `setup`, with the command that installs it |
| Digest differs | Nothing is unpacked or run |
| Proof rejected | `aborted`, kind `engine`, with the folder of the files that repeat it |
| Too many open files, or no room for another program | `aborted`, kind `engine`, with the option that lowers the number of sessions |
| A failure of Sequent itself | `aborted`, kind `internal`. Exit code 3, and never the 1 of a refuted claim |

## Testing strategy

Most of these tests use a **fake engine**: a small script that speaks the same protocol and
misbehaves on command.

| Test | Verifies | Where | Covers |
|------|----------|-------|--------|
| SQ07-T1 | A formula nested 200,000 deep leaves the VM running | `engine/session_test.exs` | R1 |
| SQ07-T2 | Every supported machine has two digests; a changed byte in an archive is refused before unpacking | `engine/setup_test.exs` | R2 R3 |
| SQ07-T3 | A local copy with another digest is refused, and so is a path where nothing is | `engine/setup_test.exs` | R4 |
| SQ07-T4 | The proof rules in the package have the recorded digest | `engine/setup_test.exs` | R5 |
| SQ07-T5 | Missing program, program that exits at once, program that answers wrongly | `engine_test.exs` `engine/session_test.exs` | R6 |
| SQ07-T6 | The fake engine prints its environment, folder and arguments | `engine/life_test.exs` | R7 |
| SQ07-T7 | Same verdicts for one, two and eight sessions, in any order of claims, and with sessions that are new each time | `engine_test.exs` `engine/life_test.exs` | R8 R13 R14 |
| SQ07-T8 | The fake engine crashes, hangs, lies, answers late, answers twice, and answers with an old token | `engine/session_test.exs` `engine/life_test.exs` | R9 R10 R11 |
| SQ07-T9 | A question that waited too long in the queue never reaches the engine | `engine/session_test.exs` | R12 |
| SQ07-T10 | No engine is left after stop, `System.halt/1`, a crash of the owner, and `kill -9` of the VM | `engine/life_test.exs` `engine/session_test.exs` | R15 |
| SQ07-T11 | An engine that says "closed" for a false case never causes `proved` | `engine/certificate_test.exs` `claim_test.exs` | R16 R17 R21 |
| SQ07-T12 | Changed goal, removed assertion, extra assumption, proof of another problem, a proof with `include` or a declaration, one with a `trust` step, one marked `incomplete` | `engine/certificate_test.exs` | R18 R19 R20 |
| SQ07-T13 | Values that do not fail when the code is run, values of all kinds, values from an engine that hangs, dies or says something else: none of them causes `refuted` | `candidate_test.exs` `engine/session_test.exs` | R22 |
| SQ07-T14 | Stress: thousands of questions on eight sessions while engines are killed at random; every answer belongs to its question | `engine/life_test.exs` | R9 R11 R13 |
| SQ07-T15 | A claim with a place that can fail asks for no certificate; one that is proved has one for each place that was left out; an engine that lies about a place proves nothing | `claim_test.exs` | R16 R23 |
| SQ07-T16 | The same answers and counts with and without helpers, also when most questions run out of steps; nobody helps while everybody is busy | `engine/crew_test.exs` | R13 R24 |
| SQ07-T17 | Two questions that are too long for the session: the second attempt closes one and finds the other one open | `engine_test.exs` | R25 |

## Sources

- [R.04](../research/R.04-engine-choice.md),
  [R.12](../research/R.12-separate-program-or-inside-the-vm.md)
- [cvc5 proofs](https://cvc5.github.io/docs/latest/proofs/output_cpc.html),
  [Ethos](https://github.com/cvc5/ethos)
