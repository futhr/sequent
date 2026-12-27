---
sequent:
  id: "R.17"
  topic: "Comparing versions, held out"
  category: research
  status: complete
  created: "2026-12-26"
  updated: "2026-12-27"
  decision: adopted
  tags: ["equivalence", "measurement", "plan"]
---

# R.17 - Comparing versions, held out

## Summary

[R.14](R.14-comparing-versions-on-public-history.md) left one question open: is `--against` good enough to approve a
refactoring? Five libraries that nobody had looked at were to decide, and a third of their edited functions had to be `same`.

The result is **68%**, twice what was asked. **We do not count it as a pass.** Nine large commits to one library give almost all of
it. In commits with at most twelve edited functions, which is what people review, **4 of 115** are `same`: 3.5%.

These are the numbers of the first day. A second measurement corrects them, see [below](#measured-again): 195 of the answers had left out a condition.

The rule was badly chosen, and it was ours. So the comparison is presented as a way to find differences, and not as a way to
approve a change.

## Method

The rule of [SQ.12](../specs/SQ.12-benchmarks-and-conformance.md), without any change, for `ecto` 3.15.0,
`gettext` 1.1.0, `nimble_parsec` 1.4.2, `makeup` 1.2.3 and `earmark_parser` 1.4.49. It was run once. The prover is that of commit
`61a8ca0`, limits at their defaults, Elixir 1.20.4 on OTP 29, Apple M5 Pro.
`mix run bench/history.exs --held-out` repeats it.

Only numbers were looked at: no commit, no function, no single answer. So the set can be used again.

## Results

| Library | Edited | `same` | `same_if` | `different` | `open` |
|---------|-------:|-------:|----------:|------------:|-------:|
| `earmark_parser` | 132 | 69 | 35 | 5 | 23 |
| `ecto` | 625 | 502 | 27 | 2 | 94 |
| `gettext` | 65 | 3 | 0 | 2 | 60 |
| `makeup` | 3 | 0 | 0 | 2 | 1 |
| `nimble_parsec` | 20 | 0 | 0 | 3 | 17 |
| **All** | **845** | **574 (68%)** | **62 (7%)** | **14 (2%)** | **195 (23%)** |

Half of the functions took less than 0.08 s, nine in ten less than 1 s, and the slowest took 7 s.

### The same numbers, commit by commit

| | Tuning set | Held-out set |
|---|-----------:|-------------:|
| Commits | 57 | 51 |
| Edited functions | 247 | 845 |
| `same`, of all functions | 22% | 68% |
| `same`, in commits with up to 12 edited functions | 22 of 141 (16%) | 4 of 115 (3.5%) |
| `same`, in larger commits | 32 of 106 (30%) | 570 of 730 (78%) |
| Commits in which all functions are `same` | 6 | 0 |
| Commits with a function that is `different` | 23 | 8 |

Nine commits to `ecto` have around sixty edited functions each, and 500 of the 574 come from there. The 845 edits are of only
247 functions, so many of these are the same functions again and again. When a commit touches so many functions, most of them
changed in some small way that hardly matters. To prove that is right and useful, but it is not what
the question was about.

In the median commit of both sets, no function is `same`.

## Why the rule was wrong

It counted functions, and a commit with sixty functions counted sixty times. The person who runs `--against` asks about one commit.
We could have seen this in the first set, where one commit to `mint` gives 28 of the 54. We did not look.

There is a second reason for care. The words in a commit message, such as "simplify" or "optimise", often announce a change of
behaviour or a loop that was written in another way. For the first the right answer is `different`, and the second is what the prover is worst at. So
these sets are hard on purpose, and `--against` may do better on your edits. We have no number for that.

## Decision

1. **`--against` finds differences.** The README, the guides and the help text say so. They do not call it a way to
   approve a refactoring, and they give both numbers.
2. **It stays.** When it says `different`, there is a call to try, and it was right each time. When it says `same`,
   it was never contradicted by a run. For the rest, it still runs both versions on the same inputs.
3. **From now on, commits count.** A result names the share for commits with up to twelve edited functions, and the median commit.
   The target for calling it more than a finder of differences is that in half of such commits at least half of the functions are `same`.
4. **A third set would decide that**, by the same rule: `req`, `tesla`, `oban`, `floki` and `credo`. Nobody looks at it before there is a reason
   to expect another result.
5. **No work on two loops for now.** An induction over two versions of a loop was the next idea for this. In the tuning set, about six
   open edits have that form, so it could gain two or three points there. Most of the open functions are private and have no `@spec`. To
   find out what such a function can be called with is worth more, for the comparison and for everything else.

## Measured again

On 2026-12-27 the same 845 functions were compared once more. Nothing had been changed because of this set, but a lot had been repaired since.

| | First time | Second time |
|---|-----------:|------------:|
| `same` | 574 | 367 |
| `same_if` | 62 | 259 |
| `different` | 14 | 15 |
| `open` | 195 | 204 |
| `same`, in commits with up to 12 edited functions | 4 of 115 | 2 of 115 |

**The first numbers were too good.** 195 functions went from `same` to `same_if`. They reach changed code through a call that does not name its
module, such as `adapter.insert(...)`. The first version did not see that, and said `same` without a condition. No run contradicted one of these
answers, but they claimed more than was shown. The rule is SQ13-R26 in [SQ.13](../specs/SQ.13-same-behaviour.md).

Twelve more went from `same` to `open`. Eleven of them are one function of `ecto`, whose question is now too large for its limits. One function
is newly `different`, with a call that shows it.

The conclusion stays, and is stronger: `--against` finds differences, and does not approve a change.

## Sources

- [R.14](R.14-comparing-versions-on-public-history.md), the first measurement and the promise to repeat it
- [SQ.12](../specs/SQ.12-benchmarks-and-conformance.md), the rule for the sets
- [SQ.13](../specs/SQ.13-same-behaviour.md), what is compared
