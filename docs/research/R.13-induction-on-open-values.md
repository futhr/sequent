---
sequent:
  id: "R.13"
  topic: "Induction on open values"
  category: research
  status: complete
  created: "2026-12-26"
  updated: "2026-12-26"
  decision: adopted
  tags: ["induction", "types", "design"]
---

# R.13 - Induction on open values

## Summary

The first prototype gave each value its own type and could do induction. The second had one type for
every value and could read almost all code, but had no induction. The plan was to keep both forms
and find out later how they share a problem. This note tried the simpler way: induction directly on
the open form. It worked on the first claim that was tried. Sequent has **one form of value** and no
typed layer.

## Question

Can a claim about a loop over a list be proved by induction when the engine knows only that every
value is "an integer, or an atom, or a list cell, or ..."?

## Method

The claim is the running example of [SQ.02](../specs/SQ.02-contracts-and-capture.md): the sizes that
`pick/2` chooses never add up to more than the limit. The step of the induction was written by hand
as a problem for cvc5 1.5.0, in the form that the library will produce:

- One type for all values, with a case for each kind.
- "A list of positive integers" is a predicate with one equation for each shape: the empty list, and a
  cell.
- `pick/2` and the sum each have two functions: the value, and "does it fail to return". Each has one
  equation for the shape at hand.
- The assumption for the tail holds for every allowed limit. It says that both calls return, that the sum
  is an integer, and that it is at most the limit.

Two versions were asked: the right one, and one with a planted bug that forgets to lower the limit.

## Results

| Version | Answer | Time |
|---------|--------|-----:|
| Right | closed | 10 ms |
| Planted bug | stays open, after 200,000 counted steps | 3 s |

cvc5 also wrote a proof for the first one in its safe mode, with 609 steps. Ethos accepted it for this
problem. The same proof was rejected for the problem with the bug, because it uses an assumption that
the other problem does not contain.

Two details matter for the library:

- Ethos prints a note about each `:pattern` that it skips. The rule for reading its output allows for
  that (SQ07-R20).
- An open case costs far more time than a closed one. The small budget therefore comes first for every
  case, and random runs come before both.

## What this decides

The typed layer is dropped from the specs, with all the rules about when a value may cross from one
layer to the other. There is one evaluator, one kind of problem and one set of traps.

What is lost: the engine sees more cases for each value. On this claim it did not matter.

## Limits

One claim, one step, written by hand. It shows that the approach works, not how often. The typed
prototype proved 62 of 86 public induction problems with cvc5. The first task of M3 is to run the
same problems on open values. If the result is far lower, the likely answer is to tell the engine
more about each variable's kind, and not to bring back a second form.

## Decision

Adopted. It replaces the plan for two layers in earlier drafts of SQ.03 to SQ.05.
