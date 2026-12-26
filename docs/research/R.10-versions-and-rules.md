---
sequent:
  id: "R.10"
  topic: "Comparing versions, and rules as data"
  category: research
  status: complete
  created: "2026-12-26"
  updated: "2026-12-26"
  decision: adopted
  tags: ["equivalence", "refactoring", "rules", "prototype"]
---

# R.10 - Comparing versions, and rules as data

## Summary

Two uses need no contract at all, and both worked in the prototype.

**Same behaviour as before.** On 52 real refactoring commits of one library, 147 of 433 edited functions were proved to behave the same, and 29 more under a condition that the answer names. Both
real versions then ran on 32,100 random inputs for the pure ones, and no `same` was contradicted.

**Rules as data.** Questions about 5 to 200 access rules were answered in 10 ms to 2 s, by reading an
ordinary rule interpreter that knows nothing of Sequent.

Same behaviour comes first, before contracts ([SQ.13](../specs/SQ.13-same-behaviour.md)). Rules follow
after 0.1 ([SQ.14](../specs/SQ.14-rules-as-data.md)).

The commits are not published, so those numbers cannot be repeated from this repository. The edits and the rule sets can: they were written for the test.

## Same behaviour as before

### How

Both versions are read side by side. A function with the same content on both sides is one unknown
function in the proof. Each edited function is compared alone, while the others are assumed to be the
same. At the end, only chains without a gap count.

### Edits with a known answer

62 small edits were written, 16 harmless and 46 that change something: another binary type, `1` to `1.0`,
effects in another order, an effect done twice, a struct default, a helper's helper, `rescue` of
another error.

| | Result |
|-|-------:|
| Harmless edits proved `same` | 16 of 16 |
| Real changes called `same` | 0 of 46 |
| Real changes answered `same_if` with a condition that is false | 1 |

The first run was worse. It found 9 of 16, and called four real changes `same`:

- `1` to `1.0` was not seen as an edit, because the script compared texts with `!=`. In Elixir
  `1 == 1.0` is true.
- Three edits did `Enum.each(list, &send(pid, &1))` twice or in another order. The library call counted
  as pure, although the function it was given is not.

### Real commits

The set is every commit of one library whose title starts with "refactor" or "perf" and that
changes library code but not its dependencies: 53. One old version did not compile. Two commits ran
out of time and are counted with what they had answered.

| Answer | Functions |
|--------|----------:|
| `same` | 147 |
| `same_if`: another edited function is still open | 18 |
| `same_if`: a named `@spec` must hold | 11 |
| Open | 254 |
| Too big | 3 |

The median was 74 ms for each function, and nine in ten took under 2.2 s, on a busy machine. In 15 cases
the tool found by itself which new helper replaces which old one.

Then both real versions ran on the same random input, private functions included:

| Answer | Pure functions | Calls | Any difference |
|--------|---------------:|------:|---------------:|
| `same` | 107 | 32,100 | 0 |
| `same_if` | 11 | 3,300 | 0 |
| Open | 115 | 34,497 | 42 functions |

Of the 32,100 calls, 13,285 returned a value. In the others both versions raised, which is weaker
evidence: 5 of the 107 functions never returned on random input, and 29 more did so fewer than 30
times.

"Open" is a useful list, because more than a third of its pure functions really changed. Most of those
changes only show for input that no caller passes. The prototype was improved on this library, so
its numbers flatter it. In eight commits of two other libraries, only 7 of 35 edited functions were
`same`: 6 of 19 in a rule-engine wrapper and 1 of 16 in a calendar library. **How it does on code that
was not used for tuning is the main open question**, and M2 measures it on five public libraries.

One open function was a real change behind a harmless title. A clean-up had replaced a default written
with `||` by the default argument of a map lookup. The two differ when the key is there and its value
is `nil`.

### Proofs for these answers

A `same` counts only with a proof that others can check. This was tried on all 140 questions that Z3
closed in 14 of the commits. cvc5 closed every one and wrote a proof, in 20 ms (median). Two
independent checkers accepted all of them. [R.04](R.04-engine-choice.md) shows how Ethos also makes
sure that each proof is about the right problem.

### What stays open, and why

| Cause | Answer in the design |
|-------|----------------------|
| `map` then `join` became `map_join` | A tested list of library equalities, SQ13-R19 |
| A clause was removed that callers never reach | `open`; a person decides |
| A new algorithm, such as a sweep instead of a sort | Comparison on short lists; a full proof needs induction |
| `try`, `receive`, protocols | Unknown for now |

## Rules as data

The test used a small interpreter of the kind that many applications have: rules are maps, the first
match wins, the default is "deny". It was written without thinking of proofs. The reader ran it on
fixed rules and an open request.

| Rules | Same answers, with one dead rule added | No new access after a rule became "deny" | New access through one rare rule |
|------:|------:|------:|------:|
| 5 | proved, 25 ms | proved, 10 ms | found, 20 ms |
| 20 | proved, 27 ms | proved, 50 ms | found, 82 ms |
| 50 | proved, 67 ms | proved, 56 ms | found, 160 ms |
| 100 | proved, 141 ms | proved, 121 ms | found, 294 ms |
| 200 | proved, 204 ms | proved, 240 ms | found, 1,613 ms |

20,000 random requests never found the rare rule, in any row. The solver did, and the interpreter
confirmed four of the five requests it gave. For 100 rules the solver gave no plain example, so the
tool would have to answer `unknown`.

The same was tried on policy files with a real parser and a real matcher: six
questions such as "can rule 1 and rule 3 both match". All six answers were right, in 30 to 90 ms after
the first.

Two lessons came out of this.

- **Know as much as possible before asking.** The first version forgot what it knew at `rule["when"]` and
  needed 20 s for 20 rules. Keeping known values through every step made it over a hundred times
  faster.
- **A solver's example is only a hint.** In one version it "found" new access that the interpreter did
  not confirm. Only the replay showed that.

## Not shown

- A fair share of `same` for code that was not used for tuning. Applications with a database were not
  tried.
- Rules that use floats, regular expressions or the clock.
- For rules, cvc5 answers the "yes" questions, more slowly, but could not give an example for the "no"
  questions. Z3 or a search on real inputs has to do that.
- Z3 skipped one rule of array logic to be fast (`smt.array.extensional=false`). That can only create
  more "may not hold" answers.
