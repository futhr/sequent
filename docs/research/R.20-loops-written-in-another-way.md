---
sequent:
  id: "R.20"
  topic: "Comparing loops that were written in another way"
  category: research
  status: complete
  created: "2026-12-26"
  updated: "2026-12-26"
  decision: adopted
  tags: ["equivalence", "induction", "measurement", "soundness"]
---

# R.20 - Comparing loops that were written in another way

## Summary

Somebody replaces `Enum.map(f) |> Enum.sum()` by `Enum.sum_by(f)`. That is about the most ordinary clean-up there is in Elixir, and `--against`
had nothing to say about it. Of 33 such rewrites it recognised 5. Now it recognises 29, and still none of the seven that look just as harmless
and are not.

Four things together do this: short forms are read as long ones, two loops are compared by induction, only the place that was edited is
looked at, and what stays open is at least settled for short lists.

A generator then rewrote 3,540 random pipelines. No answer was wrong, and 64% of the harmless edits were proved. On the refactoring commits of
real libraries it changed almost nothing, and that is worth knowing too.

While building it we found a mistake that was there from the start. A function that sorts with `Enum.sort(list, Price)` was
called `same` without any condition although `Price.compare/2` had been changed. That is repaired, and it was the more important result of the
two.

## The question

[R.14](R.14-comparing-versions-on-public-history.md) and [R.17](R.17-comparing-versions-held-out.md) had shown where comparing versions gives
up. One reason stood out because it is so common: a loop, or a call of `Enum`, that now looks different. For the solver both are just names. It
knows that `Enum.map(list, f)` is the same as `Enum.map(list, f)`, and nothing more.

We wrote down 33 rewrites that we would accept in a review without a second look, and seven that we would perhaps accept and should
not. Then we tried what helps.

## What helps

**Long forms.** Some functions of the library are only a short way to say something else. `Enum.sum_by(list, f)` is a sum over a `map`, and
`Enum.reject(list, f)` is a `filter` with the condition turned around. When two versions are compared, such a call is read as its long form. For
each of them a test runs the real function and the long form with the same arguments, also with strange ones. This was needed: `Enum.flat_map([], f)`
gives `[]` even when `f` takes two arguments, and `Enum.map([], f)` raises.

**Induction.** The claim is the same as always: both return the same value, or neither returns. It is proved for the empty list, and for a list with one
more element if it holds for the rest. The proof may use what one step of `Enum.map/2` does, and nothing that the project says
about itself. A `@spec` that was believed here would turn `same` into `same_if` for no good reason.

**Only the edited place.** The generator showed the next gap at once. `list |> Enum.map(f) |> Enum.sort()` became
`list |> Enum.flat_map(&[f.(&1)]) |> Enum.sort()`, and nothing was proved, because an induction over the whole line has to say something
about sorting. But both versions sort. If the part before it gives the same list, so does the line.

So the two versions are laid side by side. As long as they are built in the same way, we go further in. Where they differ, there are two small
pieces of code with some variables. If they do the same for all values of the variables, then the functions do the same, no matter what
stands around these pieces. This even works for functions that write to a file, as long as the edited piece does not.

**Short lists.** A loop that collects something, like `go([x | rest], sum) -> go(rest, sum + x)`, needs a clever claim about every possible
`sum`. We do not look for one. Instead the claim is proved for all lists with up to four elements, whatever the elements are. The answer
stays `open`, but now says how far it goes. If the claim fails, it fails for a small list, and the solver names one.

## What we saw

| Set | Before | Now |
|-----|-------:|----:|
| 33 harmless rewrites, proved | 5 | 29 |
| 7 harmful ones, proved | 0 | 0 |
| 14 loops that collect something, settled up to four elements | 0 | 14 |

The mistakes in the test set are of the kind that random input misses. One version handles the element `48_213` in another way, one makes a difference
only when two neighbours are exactly 7,001 apart. Both are now shown as `different`, with a list of one and of two elements.

The generator takes the random pipelines of [R.19](R.19-random-claims.md) and says one step of each in another way. In half of them it also makes a
small mistake: a number that is off by one, a `>=` for a `>`, two steps swapped. The prover sees no run. Then both versions run
with 400 random lists.

| Random edits | |
|--------------|---:|
| Edited functions | 3,540 |
| With a difference in some run | 1,074 |
| Proved to be the same | 1,586 |
| Of these, with a difference | 0 |
| Settled for short lists only | 252 |

"Harmless" in the summary means that no run showed a difference, so a few edits with a very rare one are counted as harmless and as missed.

The limits are tight, because whoever compares versions waits for the answer: 20,000 steps, and one induction step at a time. Larger ones took
twice as long on the history set and found nothing more.

### On real commits

This is the history set of [R.14](R.14-comparing-versions-on-public-history.md), with everything that was built since then:

| Library | Edited | `same` | `same_if` | `different` | `open` |
|---------|-------:|-------:|----------:|------------:|-------:|
| `decimal` | 67 | 2 | 3 | 17 | 45 |
| `jason` | 66 | 5 | 10 | 13 | 38 |
| `mint` | 60 | 36 | 2 | 4 | 18 |
| `nimble_options` | 5 | 1 | 0 | 0 | 4 |
| `plug` | 49 | 10 | 0 | 15 | 24 |
| **All** | **247** | **54 (22%)** | **15 (6%)** | **49 (20%)** | **129 (52%)** |

The number of `same` is what it was in R.14. So the list of rewrites went from 5 to 29, and real commits did not move. Three functions of `jason` became `same_if`,
and that is all. People who tidy a loop often change something else in the same commit, and most open functions there are parsers that go
through a binary byte by byte.

No function that was `same` in R.14 is `different` now. One is `open`: a proof in `decimal` that had depended on luck with the order of the questions.

The set was useful in another way. Our first version of the repair below put a condition on 15 functions of `mint` for no reason, and the set showed it. It also
showed that two functions of `plug` had become `open` since R.14. Both have a proof, but it was asked for last, after two questions that used
up the limit. It is now asked for second. Both are `same` again, and the comparison takes less time than before.

## The mistake that we found

```elixir
def cheapest(offers), do: Enum.sort(offers, Price) |> hd()
```

This calls `Price.compare/2`, but it does not say so. We compare what a function says. So when `compare/2` was turned around and somebody tidied `cheapest/1`
in the same commit, the answer for `cheapest/1` was `same`, without a condition. The change to `compare/2` itself was reported. Still, `same` is a promise, and
this one was wrong.

It is the same with `"#{user}"`, which ends up in the project's own `String.Chars`, and with `handler.run(event)`, where the module comes
from outside. The spec had a sentence for this: calls whose target is only known at run time "are the outside world". That was too easy. The
outside world is what the project does not contain.

Now each answer is checked for calls that do not name their target, also those inside of the library. The library is well-behaved here: it nearly always names the
function and only leaves the module open. So the search is for changed functions called `compare/2`, `run/1` and so on, and an answer
depends on each one that it finds. If those are the same, the condition goes away. On the history set no answer has a condition for this reason.

## What stays open

- Loops that collect something, beyond short lists.
- Two sorts in a different order, two nested loops exchanged, and other facts about the result of a loop. They need a fact about lists that somebody
  states and proves once.
- Two edits that only make sense together, such as `Enum.map(&{&1, 1})` early and `elem(&1, 0)` late. The smallest place that contains both is
  often the whole function.

## Decision

Adopted, for `--against` and for the remark about short lists on claims of the project itself. The random edits run every night with the other
random claims. No general method for loops that collect something is planned until a real project asks for it.
