---
sequent:
  id: "R.09"
  topic: "Open-world reading"
  category: research
  status: complete
  created: "2026-12-26"
  updated: "2026-12-26"
  decision: adopted
  tags: ["evaluation", "coverage", "soundness", "prototype"]
---

# R.09 - Open-world reading

## Summary

The first prototype refused every function that contained something it did not know. It could read
19% of the pure functions in three libraries. A second one refused nothing. What it did not know
became "any value, or a raise", and the answer named it. In one library it read 209 of 210 pure
functions, where the first one had read 43. It proved none of 222 false laws. Sequent reads code
this way.

The code that was read is not published, so these numbers cannot be repeated from here.

## The idea

If a claim holds even when an unknown call may return anything or raise, then it holds for what the
call really does. So an unknown part can cost a proof but cannot create one. The argument needs
three things, and each was broken at least once while building this:

1. The unknown must allow **everything** that the real part can do, effects included.
2. What is said to be known must be true.
3. Two unknowns may be treated as equal only if they really are.

## How it works

| Part | How it is read |
|------|----------------|
| Any value | One type with a case per kind: integer, atom, binary, list, tuple, map, other |
| `@spec` of arguments | An assumption. A part that is not understood is left out, which is weaker and safe |
| `@spec` as a goal | Checked in full, or "not checkable" |
| Pure function that is not read | Same input, same answer |
| Effect | A new answer each time |
| Float, regular expression, hash, function value | "Other", carried but not opened |
| Function that is cheap to read | Read. If it gets too large, reading stops and it counts as unknown |
| Elixir library functions | Read from their own compiled code |
| Erlang's library and built-in functions | Another compiled form, so not read. About 120 of them need a model |
| Values that are already known | Computed, so loops over a known list end |

The solver gives one of three answers: the claim holds, it may not hold, or it gave up. The last two
are both `unknown`. Only a run of the real code can refute.

## Results

Z3 answered. One call usually took 10 to 100 ms.

**False laws.** Of the 222 false laws from [R.07](R.07-attack-on-the-prototype.md) that load, none was
`proved`. 28 were answered `proved_if_returns`: they are false only because the call raises, which that
answer allows. Run on real input, none of them ever returned `false`. Three were answered "never
returns", which is right. Of 40 trap laws, 10 were proved, all true ones.

**Real claims.** Eighteen claims about modules from real applications: access, sign-off, a cost split,
alert conditions, delegation. All 13 true ones were proved, 4 in full and 9 "if it returns", with a
median under 100 ms and nothing written but the claim. The 5 false ones were not. The first run
proved only 5. The others were stopped by four small gaps in the reader and by types in the claims
that were too loose. Most answers named the gap, which made it quick to fix.

**Nothing written at all.** All 481 public functions with a `@spec` in one library were read,
except 2 that were too big. Of the 210 pure ones, 84 were shown never to raise. 160 functions return
what their `@spec` says whenever they return. 187 have a `@spec` that could not be checked yet. The
median was 18 ms for each function, and the slowest took 1.7 s.

**Against the real code.** The last two answers were tested on random input: 127 pure functions,
18,582 calls that returned, and no contradiction.

**Certificates.** 38 answers in the new form were checked as in [R.04](R.04-engine-choice.md), and each
proof was accepted. Four other questions got no answer in cvc5's safe mode. A constant array had
to be replaced by plain facts first. 140 more, about unchanged behaviour, are in
[R.10](R.10-versions-and-rules.md).

## Mistakes found on the way

| Mistake | Effect | Found by |
|---------|--------|----------|
| `same(x, x)`: a variable repeated across arguments lost its meaning | False proof | Attack laws |
| `bitstring()` read as `binary()` | False proof | Attack laws |
| Two captures of a function with effects counted as equal | Possible false proof | Review |
| "Pure" remembered too early inside a cycle | Possible false proof | Review |
| `Enum.each(list, f)` counted as pure although `f` was not | False "same" | Edits with a known answer, R.10 |
| Primitives were pure unless they were on a list of known effects | Possible false proof | Review |
| Reading the logger used up the reading budget | A proof was lost | Rerun |

So "unknown is safe" is a good rule and not a guarantee. The traps, the generator and the comparison
with real runs are needed as much as before.

## What it costs

An answer is often `proved_if_returns`, because an unknown call may raise. That says less than
`proved`, and the message must make it clear.

Loose types hurt. "Facts is any value" made a law about `facts.objection` unprovable, and "facts is a
map" fixed it. A `@spec` with `map()` also allows structs, which have their own access rules.

One type for all values gives the solver more cases than a typed form would. Whether induction still
works was left open here, and is answered in [R.13](R.13-induction-on-open-values.md).

## Decision

Adopted.

1. The rule changes from "refuse" to "any value, or a raise, and named".
2. `proved_if_returns` becomes a verdict of its own.
3. Elixir's library functions are read from their own code. Models are for Erlang's functions.
4. Purity is an allowed list at every level, primitives included.
