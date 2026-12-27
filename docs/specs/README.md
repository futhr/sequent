# Specs

To follow a check through the implementation, start with the
[architecture index](../README.md#find-a-code-path).

Use the status at the top of each spec to distinguish implemented requirements from
planned work. In HexDocs, each page shows the status and last update below its title.
The source file keeps the full metadata for tooling. See the [task list](../tasks/sequent-tasks.md)
for progress on each milestone.

| Spec | Defines | Milestone |
|------|---------|-----------|
| [SQ.01](SQ.01-scope-and-verdicts.md) | What a proof means, verdicts, scope | M0 |
| [SQ.02](SQ.02-contracts-and-capture.md) | Reading compiled modules; what a developer writes, at zero cost | M1, M3 |
| [SQ.03](SQ.03-program-meaning.md) | What Elixir code means, and what is left open | M1 |
| [SQ.04](SQ.04-values-types-and-problems.md) | Values, types, and the text of a question | M1 |
| [SQ.05](SQ.05-proof-search.md) | Random runs, cases, induction | M1, M3 |
| [SQ.06](SQ.06-soundness-gates-and-trust.md) | When `proved` may be said, and what is trusted | M1, M3 |
| [SQ.07](SQ.07-engines-and-confirmation.md) | The engine, sessions and certificates | M1 |
| [SQ.08](SQ.08-incremental-checking-and-receipts.md) | Speed, cache and receipts | M4, M7 |
| [SQ.09](SQ.09-developer-interface.md) | Command, messages, sweep and CI | M1, M2, M4 |
| [SQ.10](SQ.10-model-assisted-hints.md) | What a language model may do | M8 |
| [SQ.11](SQ.11-statistical-estimates.md) | Evidence for what cannot be proved | M9 |
| [SQ.12](SQ.12-benchmarks-and-conformance.md) | How progress is measured | M1 onward |
| [SQ.13](SQ.13-same-behaviour.md) | Same behaviour as before | M2 |
| [SQ.14](SQ.14-rules-as-data.md) | Rules as data | M6 |

If you are new here, read SQ.01, then SQ.13, then SQ.03.

## How they depend on each other

```mermaid
flowchart TD
    SQ01[SQ.01 Scope and verdicts] --> SQ02[SQ.02 Reading and contracts]
    SQ01 --> SQ03[SQ.03 Program meaning]
    SQ02 --> SQ03
    SQ03 --> SQ04[SQ.04 Values, types, problems]
    SQ04 --> SQ05[SQ.05 Proof search]
    SQ05 --> SQ06[SQ.06 Gates and trust]
    SQ05 --> SQ07[SQ.07 Engine]
    SQ06 --> SQ07
    SQ07 --> SQ08[SQ.08 Cache and receipts]
    SQ04 --> SQ13[SQ.13 Same behaviour]
    SQ07 --> SQ13
    SQ13 --> SQ09[SQ.09 Interface]
    SQ08 --> SQ09
    SQ07 --> SQ14[SQ.14 Rules as data]
    SQ08 --> SQ10[SQ.10 Hints]
    SQ01 --> SQ11[SQ.11 Estimates]
    SQ06 --> SQ12[SQ.12 Benchmarks]
```

## Conventions

- Requirements are `SQnn-Rn` and rows of the test tables are `SQnn-Tn`. Every requirement is covered by at least one row, which
  names it in the last column.
- The column "Where" has the file with the test. Names without a folder are below `test/sequent`. A row that is not built
  yet names the milestone that it belongs to.
- The status is `draft`, `accepted` or `implemented`. `accepted` means that a part is built and the rest is decided. `implemented`
  means that every row has a test.
- A requirement that turns out wrong is changed here first, then in the code. A number is never used
  again for something else.
- Evidence and rejected options belong in the [research notes](../research/README.md).
