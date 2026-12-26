---
sequent:
  id: "R.14"
  topic: "Comparing versions on public history"
  category: research
  status: complete
  created: "2026-12-26"
  updated: "2026-12-26"
  decision: adopted
  tags: ["equivalence", "measurement", "plan"]
---

# R.14 - Comparing versions on public history

## Summary

`mix sequent --against` was run on the refactoring commits of five public libraries. It proved **22%**
of the edited functions `same`. The [plan](../tasks/sequent-tasks.md) asked for a third, and said to stop
and think below a quarter. So this milestone **missed its exit test**.

No `same` was wrong. Another 7% are the same under a condition that is named, and for 19% it found
a call that really gives another result. That leaves half without an answer. A sample of those shows why:
about a third did change behaviour, and half rewrite a loop, which cannot be proved without
induction. The comparison stays, induction moves to the front, and the README states this number.

## Question

How often does the comparison give an answer on edits that nobody chose for it?

## Method

The set is fixed by the rule in [SQ.12](../specs/SQ.12-benchmarks-and-conformance.md), which was written
before any commit was looked at: the newest 20 commits per library whose first line speaks of refactoring,
simplifying, cleaning up or speed. Such a message is a claim by the author, not a fact. Many of these
commits do change what a function returns.

Each edited function ran up to 400 times in both versions, and was then compared by proof. Sequent
at commit `1fffab0`, limits at their defaults, Elixir 1.20.4 on
OTP 29, Apple M5 Pro. `mix run bench/history.exs` repeats it.

## Results

| Library | Edited | `same` | `same_if` | `different` | `open` |
|---------|-------:|-------:|----------:|------------:|-------:|
| `decimal` | 67 | 3 | 3 | 16 | 45 |
| `jason` | 66 | 5 | 12 | 14 | 35 |
| `mint` | 60 | 36 | 2 | 3 | 19 |
| `nimble_options` | 5 | 1 | 0 | 0 | 4 |
| `plug` | 49 | 9 | 0 | 14 | 26 |
| **All** | **247** | **54 (22%)** | **17 (7%)** | **47 (19%)** | **129 (52%)** |

Half of the functions took less than 0.13 s, proof included, and nine in ten less than 1.5 s. The slowest took 8 s.

The libraries differ more than anything else. Ordinary clean-up, as in `mint`, is mostly proved. `decimal` and
`jason` are number and byte loops that were rewritten for speed, and there it proves next to nothing.

### What the open ones are

Thirty of the open answers were drawn at random and read one by one.

| What the edit was | Count |
|-------------------|------:|
| A loop was written in another way, or calls one that was | 15 |
| It changed the result for some input | 9 |
| Only line numbers inside quoted code had moved | 2 |
| The same, if several unedited helpers are read together | 2 |
| Bit arithmetic on bytes | 1 |
| Could not be decided by reading | 1 |

One reading of thirty is a rough guide, not a measurement. It suggests that around a third of the edits that
kept their behaviour are proved today, and that most of the others wait for induction.

### What was changed because of this

- Line numbers inside quoted code no longer count as an edit. Thirteen functions left the list.
- A helper that was not edited can be read in place, one at a time. This proved nothing more on this set. It
  stays because it is cheap and closes a gap that a test shows.
- A private function is judged by its callers when it is not the same for every input. This proved two more.
- Functions that use only the process dictionary are run too. Nearly all of `decimal` was not run before.
- After two questions that used up their steps, a function is left open. Before, single functions took minutes.

All of these came from looking at this set. It is a tuning set from now on.

## Decision

1. **The comparison stays.** It answers for half of the edits, its `same` was never wrong, and `different`
   comes with a call to try. For an `open` function it still reports how many runs agreed.
2. **It is described by its number.** The README says what share to expect, and that rewritten loops stay open.
3. **Induction comes next.** It was planned for contracts. It is also what the largest group of open answers
   needs: a proof that two loops agree is an induction over their shared input.
4. **A new set decides.** After induction works, the same rule is applied to `ecto`, `gettext`,
   `nimble_parsec`, `makeup` and `earmark_parser`. None of their commits have been looked at. If fewer than a third of
   those edits are `same`, the comparison is no longer presented as a way to approve a refactoring, only as a
   way to find differences.

## Sources

- [R.10](R.10-versions-and-rules.md), the prototype: 34% on the code it was tuned on, 20% elsewhere
- [SQ.12](../specs/SQ.12-benchmarks-and-conformance.md), the rule for the set
- [SQ.13](../specs/SQ.13-same-behaviour.md), what is compared
