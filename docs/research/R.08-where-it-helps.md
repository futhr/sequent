---
sequent:
  id: "R.08"
  topic: "Where it helps, and where not"
  category: research
  status: complete
  created: "2026-12-26"
  updated: "2026-12-26"
  decision: adopted
  tags: ["use-cases", "coverage", "bug-history"]
---

# R.08 - Where it helps, and where not

## Summary

A survey of existing Elixir code asked where a proof would have mattered. The answer is a few small modules in each application: money, permissions, sign-off,
readers of outside data, rule engines. Of 192 bug fixes drawn at random, a contract could have caught
about 7 in 100. This note says what that asks of the design.

The code that was surveyed is not published, so nothing here can be repeated from this repository.

## Method

- 396,367 functions were parsed.
- Code, specs, notes and fix history were read for places where a proof would matter. Suspected
  defects were run on copies.
- 192 fix commits were drawn at random. Each was judged by one question: would a
  contract that someone could plausibly have written before the bug have caught it?

## How much code is in reach

| Measure | Result |
|---------|-------:|
| Functions that look pure | 48% |
| Public functions with a `@spec` | 86,450 |
| Of those, pure | 36% |
| Pure ones that need only integers, atoms, lists, tuples and records with fixed fields | 16% |
| The same, once plain `map()` works | 21% |

No single feature is missing. In the money code, `map()` alone goes from 20% to 41%. In the libraries,
maps with keys and struct types matter most. Every new type or library model adds a few percent. A
tool that refuses what it does not know would stay far from most of this code for years. That is the
main reason for [R.09](R.09-open-world-reading.md).

Library functions have the same long tail. The pure code uses 783 different ones. With handwritten
models, the top 120 cover 79% of the pure functions. But Elixir's library can be read from its own
compiled code instead. Below it are only 472 functions of Erlang's library and the VM:

| Primitives modelled | Pure functions whose library calls are all covered |
|--------------------:|---------------------------------------------------:|
| 80 | 80.3% |
| 120 | 90.7% |
| 200 | 97.8% |

## How many real bugs it would have caught

| Of 192 random fixes | Share |
|---------------------|------:|
| A contract plausible beforehand would have caught it | 13, or 6.8% (95% interval 4.0 to 11.2) |
| The existing `@spec` alone would have | 2.1% |
| Out of reach: database, processes, user interface, configuration, other systems | 77.6% |

In small libraries the first number is 22.7%. For 6 of the 13, a property test would have been as easy.
The most repeated shape is an error that turns into "not found", an empty list or a default: 9
commits.

**This is a tool for a few critical modules in each application, not for all of its code.** In an
application with a database at its centre, about 12% of the public functions are pure and hold real
logic, and 10 to 40 small modules are worth it. Access policies in SQL, locks and tenancy need other
tools.

## Where it would help

Every family below was found in more than one application.

| Family | Example claim | What it needs |
|--------|---------------|---------------|
| Splitting money | The parts add up to the total | Integers, folds |
| Prices and ranges as data | Tiers that pass the check bill every unit once | Rules as data, a law through a validator |
| Permissions | A delegated grant never allows more than its parent | Open maps, unknown matcher functions |
| Fail closed | Missing or unknown evidence never means yes | Atoms, tagged results |
| Sign-off and voting | Nobody is counted twice. A final state stays final | Maps with string keys, sets |
| Readers of outside bytes | Never raises, returns only what the `@spec` lists | Nothing to write |
| Caller and callee | The caller handles every answer that the callee can give | Nothing to write |
| Two versions agree | Fast path and slow path, rewrite and original | [SQ.13](../specs/SQ.13-same-behaviour.md) |
| User rules | Can this rule ever match? Does this edit give new access? | [SQ.14](../specs/SQ.14-rules-as-data.md) |
| Encoders | A value that does not fit is refused, not cut | A check on `<<x::n>>` that needs no contract |

Eighteen claims from this list, 13 true and 5 false, were tried on real modules with the prototype of
R.09. The results are there.

Looking for claims found defects before any prover ran. In several cases the claim was already
written in a spec, in prose. Nothing had compared the prose with the code.

## What this asks of the design

1. Read any function, and name what was not understood, instead of refusing it.
2. Give value with nothing written: never raises, keeps its `@spec`, the caller handles all answers,
   same behaviour as before.
3. Treat rules and prices that are known only at run time as input to a check.
4. Allow claims about private functions inside a module that also has effects.
5. Let a value that is not understood, such as a hash or a float, still be carried and compared.
6. Let a contract name the requirement that it comes from.
7. Warn that a contract copied from a wrong document proves the wrong thing. One fix in the history
   corrected the documentation, not the code.

## Limits

Judging "plausible beforehand" is an opinion. Two readers would not agree on every commit. "Looks
pure" was decided by a list of names. The families come from reading selected modules, so they say
nothing about how frequent each one is.
