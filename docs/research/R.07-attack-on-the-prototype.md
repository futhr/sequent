---
sequent:
  id: "R.07"
  topic: "Attack on the prototype"
  category: research
  status: complete
  created: "2026-12-25"
  updated: "2026-12-26"
  decision: adopted
  tags: ["soundness", "fuzzing", "traps"]
---

# R.07 - Attack on the prototype

## Summary

Two reviewers who did not write the prototype tried to make it prove false laws. One wrote 223 false
laws, and **120 were reported as proved**. With random runs switched on, 36 still were. The causes fall
into 17 groups, but three rules cover almost all of them:

1. **Nothing unknown may become a value.** It is not "false" and not "no match".
2. **A function may be used only where it was shown to end,** and so may its induction.
3. **Names are never hashes.**

After the prototype followed these rules, none of the 223 laws was proved, and it lost none of its 24
true laws. So strictness is affordable. It has to be in the design from the first line, because
adding it later touched almost every function of the translator.

## Question

Would the prototype's design be sound if its known holes were closed, and what does closing them
cost?

## Method

1. An attack by hand, without random runs. Each law has an input on which the VM does not return
   `true`.
2. The three rules were applied to the prototype.
3. The 223 laws had guided the fixes, so they no longer prove much. A generator therefore wrote random
   laws that nobody had seen. It reports a hole when a law is "proved" and one of 600 inputs breaks
   it.
4. A second reviewer attacked the specs and ran their own laws.

## Findings

### The causes, and what forbids each

| Group | False laws | Forbidden by |
|-------|-----------:|--------------|
| `==` treated as `===`, so `1 == 1.0` was false | 11 | SQ03-R26 |
| "The model does not know" treated as a failing guard | 6 | SQ03-R6 |
| Unknown pattern treated as "does not match": pins, floats, `%_{}` | 13 | SQ03-R7 |
| Pattern matches too much, such as `<<x::binary>>` on an integer | 7 | SQ03-R7 |
| Expression dropped, and its crash with it: `validate(n) == :ok` | 16 | SQ03-R8 |
| Argument evaluated on some paths only | 9 | SQ03-R10 |
| Map key written twice: the first one won | 3 | SQ.03, construct table |
| Shortcut for `if` that ignored the guard | 5 | SQ03-R9 |
| `@spec` read too narrowly: first clause only, first range only | 9 | SQ04-R9, SQ04-R12 |
| One value with two forms | 4 | SQ04-R1 |
| Callee used outside its `@spec` | 7 | SQ06-R3, SQ06-R7 |
| Recursive argument that raises | 4 | SQ06-R3 |
| A law that loops, "proved" with a remark | 3 | SQ06-R4 |
| Two functions with one translated name | 5 | SQ03-R15 |
| Hash used as identity | 6 | SQ03-R15 |
| List function accepts a binary | 6 | SQ03-R19 |
| Library function that does not exist, wrong number of arguments | 6 | SQ03-R19 |

### Before and after

| Set | Before | After |
|-----|-------:|------:|
| 223 false laws, proved | 120 | 0 |
| Fresh random laws, false ones proved | 8 of about 3,500 | 0 of about 5,300 |
| True laws on real code, of 33 | 24 | 24 |
| TIP `isaplanner`, of 86 | 61 | 61 |
| TIP `prod`, of 74 | 34 | 34 |
| Second reviewer's false laws, proved | 8 | 0 |

The random runs took 25 to 50 seconds each. The generator found old holes with no help from us, such
as `hd([]) > 0` as a claim, and a float in a pattern.

"0 of 5,300" is weaker than it looks: 527 of those laws were proved, and only a proved law can show a
hole. The rest were refused, unknown, or crashed the prototype.

The visible price was small: of 33 functions, 27 were then shown to keep their `@spec`, where it had
been 29.

### Holes in the specs, found by the second reviewer

| Finding | Change |
|---------|--------|
| A claim that can reach a looping function could be proved without needing its equation | SQ06-R4 |
| A cached `proved` survived when the contract it used stopped holding | SQ08-R6 |
| Answers about termination had no certificate | SQ07-R16 |
| A certificate could bring its own rules with `include` | SQ07-R19 |
| Contracts are not in the compiled module, so nothing could run them | SQ02-R15 |
| A contract that raises had no meaning | SQ02-R16 |
| A callee's `@spec` that was refuted could be assumed | SQ03-R16 |
| Change detection missed `&double/1` | SQ08-R2 |

Two of these were settled by experiment: a second module in memory with everything public takes 6 ms to
build, and following functions passed by name costs nothing measurable.

## Decision

Adopted.

- Every construct has three outcomes: a value, no return, or not known.
- The false laws of both reviewers and the generator become permanent tests. The library was asked about 234 of them: 0 proved. For 15 the answer
  is "holds if this function returns", with the name of a function that does not.
- The generator runs on every change to the evaluator or the gates, with new seeds each night.
- An attack by someone who did not write the prover is repeated before each release.
