---
sequent:
  id: "SQ.06"
  title: "Soundness gates and trust"
  domain: prover
  status: accepted
  priority: critical
  created: "2026-12-25"
  updated: "2026-12-29"
  tags: ["soundness", "termination", "vacuity", "trust"]
  depends_on: ["SQ.03", "SQ.05", "R.01", "R.07"]
---

# SQ.06 - Soundness gates and trust

## Overview

A gate is a condition that must hold before `proved` may be reported. Each one exists because a
prototype, or a tool in [R.02](../research/R.02-prior-art-in-automatic-induction.md), got it wrong.

## Requirements

### Termination

- **SQ06-R1** "Does not return" is one of the things that a call can do. The equation of a function
  says that too: it does not return when one step of its code does not. So an equation is true for
  every function, also for one that runs forever, and then it says nothing about a value.
- **SQ06-R2** Measures are tried from a fixed list: the size of a value, which counts the elements of
  lists, tuples and maps with all that is inside them; the length of a binary; an integer, or the
  same integer with its sign turned around; the distance between two integers; the sum of all
  sizes; and the same sum in which each integer above zero counts as many as it says, for a counter inside a
  value. One measure is used for all calls of a function to itself. At most eight are tried.
- **SQ06-R3** In a proof by measure, a smaller instance of a claim is given only for values that have the declared types,
  that pass `requires`, and whose measure is smaller than that of the variables and not below zero.
  All instances in one question use the same measure. The engine has to show these conditions. They
  are never taken from the way the code looks. Structural induction over all list constructors
  has a separate rule (SQ06-R26).
- **SQ06-R4** A claim says that everything in it returns. A proof may lean on "this function returns
  for all arguments that its `@spec` allows" only if that was settled by itself (SQ06-R18). If it was
  not, another proof is looked for that does not need it. If there is none, the answer names the
  function and is `proved_if`.
- **SQ06-R5** Functions that call each other never support each other's ending. Each of them needs a
  measure that also covers the way through the others.

### Not returning

- **SQ06-R6** Every claim is proved together with "this expression returns". That includes values
  that are computed and not used.
- **SQ06-R7** The condition for a call covers its arguments, the callee's `@requires`, and whether the
  callee returns. When the program runs, a call that breaks a `@requires` raises nothing. The claim
  still fails there, and no `rescue` around the call makes up for it.
- **SQ06-R8** Calls to a function with `@requires` from a caller that is not checked are listed in the
  summary.

### Emptiness

- **SQ06-R9** At least one real input must pass `@requires`, if values of the types can be made at all. If
  none is found, the claim is `unknown`, kind `empty_requires`, and the message says that the
  condition may be empty.
- **SQ06-R10** The engine tries to prove `false` from the assumptions alone. If it succeeds, the claim is
  `unknown`, kind `empty_requires`.
- **SQ06-R11** The engine tries to prove that no allowed input returns. If it succeeds, the claim is
  `unknown`, kind `never_returns`.

### Unknown parts

- **SQ06-R12** Two unknown values are the same only if they come from the same pure function with the same
  input, or from the same place in two runs whose earlier calls to the outside world were all
  the same.
- **SQ06-R13** Two function values are the same only if both have the same content and the same captured
  values, or were proved to behave the same.

### Assumptions

- **SQ06-R14** Nothing is given to the engine without a proof, a measure, or an entry in the list of
  trusted parts.
- **SQ06-R15** `@trusted`, models, and callee `@spec`s that are `unknown` make the result `proved_if` at
  best. A contract or `@spec` that is `refuted` is never assumed.
- **SQ06-R16** Every report names the engine and the checker with their versions. The JSON output adds those of Sequent, Elixir and
  Erlang/OTP. An assumption that belongs to one answer is listed with that answer. The other trusted parts are the same for all
  answers, and the table above names them.

### Weak claims

- **SQ06-R17** `mix sequent --mutate` changes the code in small ways and checks again. A change that
  alters results while every claim still holds is reported as "not covered by any claim". It
  does not change a verdict. It comes with M7.

### What supports what

- **SQ06-R18** Whether a function returns is settled from the bottom up. It counts as returning only
  when every function that it calls counts already. `@spec`s are settled the other way, by the
  largest set that supports itself. That is allowed because a `@spec` says only what is true when a
  function returns. For the same reason, no `@spec` may be settled with the help of an ending.
- **SQ06-R19** What a function `@ensures` may be used in the proof of another claim. That is settled
  from the bottom up too, so contracts that lean on each other support nothing. A function never
  helps with its own `@ensures`, except as a smaller instance in an induction.
- **SQ06-R20** Everything that is said about a function with `@requires` is said only for arguments that
  pass it: that it returns, what its `@spec` promises, and what it ensures. A comparison of two
  versions leaves contracts out, because it is about what the code does.
- **SQ06-R21** The sweep reads a function first with the `@spec`s of the project believed. If the claim holds and none of them was
  used, it is done. If some were, the same is tried without them, and only what is needed then is named in the answer. If it does
  not hold even with them, less to go by cannot help, and the second reading is left out.
- **SQ06-R22** The `@spec` of a function whose code was read counts as well, when something in that code was not understood. It speaks
  only about the parts of the result that nothing is known about, and only where the function returns. Otherwise it would hide inputs
  for which the function raises, or visibly breaks its own `@spec`.
- **SQ06-R23** What the engine is told about a call holds in every branch of the code, wherever it was found out. So it never leans on
  what only one branch knows, such as that the `@requires` of the callee holds there. A condition of one branch is used for one thing
  only: to leave out a place at which nothing can go wrong while it holds.
- **SQ06-R24** A call that breaks a `@requires` does not raise, and nobody promised anything about its result. A claim about the result
  of the caller is then `unknown`, and not `proved_if_returns`.
- **SQ06-R25** A function value can break a `@requires` after it was handed to code that is not read: as an argument, as a part of one, in
  a comprehension, or in the result. It is read once for what it can get there. That is an element of the collection, what the `@spec` of a
  function of the project says, or anything at all. A call in it that may break the condition is reported at its own line.

- **SQ06-R26** Prefix induction uses structural descent on a proper list.
  For `H(t) = P(t) and (for every a, P([a | t]))` prove `H([])` and, for
  every allowed `a`, `H(t) implies H([a | t])`. Each occurrence of `P`
  includes return and truth. Use one fresh, unrestricted tail and one
  symbolic state for the whole implication. The hypothesis may help only
  the step. The list in the step has one more element than the tail.
  Do not assume callee specifications, endings or postconditions. Keep
  model assumptions visible. Missing cases, fuel exhaustion and an
  unconfirmed solver answer cannot close the induction.

- **SQ06-R27** Custom tactics may only propose steps. Validate the compiled
  data again before use. For a set of prefixes `W` always include the
  empty word. Every symbol must be in the declared alphabet. Define `H(t)`
  as the conjunction of return and truth of `P(w ++ t)` for every `w` in
  `W`. Check the entire base and the implication from `H(t)` to every
  `H([a | t])` for every allowed `a`. Only identical hypotheses may be
  omitted from the conclusion. Never use a tactic's own statement of the
  alphabet, conclusion, assumptions, solver settings or proof status.

- **SQ06-R28** "It returns" means that a call gives a value: it ends, and it does not raise, throw or exit. That is what a proof
  takes for granted about a call that was not followed, and that is what has to be shown before the condition is dropped. A `rescue`
  around the call changes nothing about this. If a function ends but raises, a law that rescues it is `proved_if` at best, and the answer
  names the function. An answer whose condition is wrong says nothing.

## Trusted parts

No proof covers these. If one of them is wrong, a `proved` can be wrong.

| Part | Why it is trusted | What holds it in check |
|------|-------------------|------------------------|
| Evaluator and models of primitives | Written by us | Comparison with the VM, generator, traps |
| Gates, and the step from cases to an induction | Written by us | Traps, attack laws, true and false twins |
| Allowed lists for purity | Written by us | Traps with an effect in every position |
| "Walking a value has no effects" | Not true for a stream over a file | Named in the answer |
| `@spec`s of Elixir's and Erlang's libraries | Written by their authors | Runs of the real functions, with random and with odd arguments (SQ04-R21) |
| "This library function returns", for about 150 of them | Written by us, after reading what each does | The same kind of runs (SQ04-R24) |
| What a library function does with one element of a list | Written by us, after reading what each does | Runs of the real functions, false twins, random pipelines (SQ04-R25) |
| Implementations of `Enumerable`, `Collectable` and `String.Chars` in the project | They are taken to give what the protocol asks for | Nothing yet |
| Scan of a proof's commands, SQ07-R19 | A few lines, written by us | Proofs with other commands |
| Ethos and its proof rules | Small, widely used, written by others | Fixed versions with a digest, altered problems |
| Prefix induction | The checker verifies the base and step. Sequent must include every constructor and use the same tail throughout. | Omit a transition, break the base, raise on one pair or fail after five cells (SQ06-T15). |
| Elixir compiler and Erlang VM | They run the code | Compare with the VM. Allow for arithmetic rewrites (SQ03-R36) and leave potentially improper appends open (SQ03-R49). Optimiser differences still fail the generated checks. The `min`/`max` case in [R.19](../research/R.19-random-claims.md) remains unexplained. |

Ethos checks every solver result used to establish a proof against the problem Sequent supplied
([SQ.07](SQ.07-engines-and-confirmation.md)). A solver suggestion on an open question is only a
candidate input. Sequent must reproduce the failure on the VM before reporting a refutation.

Ethos cannot tell whether the evaluator translated the Elixir code correctly. The gates and induction
step also rely on tests. An independent check of the full argument in Lean is planned for M7.

## What went wrong without each gate

| Missing gate | What was wrongly "proved" |
|--------------|---------------------------|
| SQ06-R1 | A false law about a function that loops, because its equation gave it a value |
| SQ06-R3 | The same law again, by an induction whose instances were not smaller |
| SQ06-R6 | `_ = div(1, a); true` for every `a` |
| SQ06-R6 | `length([div(1, n)]) == 1` for every `n` |

These four came from our own traps. An attack by others then found 17 more causes
([R.07](../research/R.07-attack-on-the-prototype.md)), and each has a requirement here or in SQ.03
and SQ.04. After the fixes the prototype still proved the same 24 laws, so strict gates are
affordable.

The prototype refused an equation to every function without a measure. That was safe, and it lost
claims about the inputs for which such a function does end. Now "returns" is part of the equation
itself, so the measure is needed in one place only: the smaller instance.

## Working rules

A wrong `proved`, whoever finds it, gets a trap test before its fix. The changelog names the
affected versions and the shape of the claims that were wrong.

Every change to the evaluator, a gate or a fact runs the trap set without random runs, because
random runs hide such mistakes. Before each release, someone who did not write the prover tries
to break it, and what they find joins the set.

## Testing strategy

| Test | Verifies | Where | Covers |
|------|----------|-------|--------|
| SQ06-T1 | Traps with loops: no measure, a wrong measure, a measure that holds for some inputs, two functions that call each other, a loop whose result is not used or is rescued | `loops_test.exs` | R1 R2 R3 R4 R5 R18 |
| SQ06-T2 | Traps with hidden raises: unused values, arguments, inside a list, in a callee | `laws_test.exs` | R6 R7 |
| SQ06-T3 | The true twin of every trap is still proved | `laws_test.exs` `loops_test.exs` | R1 R3 R6 R7 |
| SQ06-T4 | A caller that is not checked and calls a function with a `@requires` appears in the summary | `report_test.exs` | R8 |
| SQ06-T5 | `@requires` that nothing passes; assumptions that contradict; a function that always raises | `required_test.exs` `silent_test.exs` | R9 R10 R11 |
| SQ06-T6 | A false law that holds only if two readings of the clock agree, or two closures do | `laws_test.exs` `state_test.exs` | R12 R13 |
| SQ06-T7 | What a problem says about the library is compared with the real functions, fact by fact. The last JSON object names all versions | `reading_test.exs` `command_test.exs` | R14 R16 |
| SQ06-T8 | `@trusted` and an unknown `@spec` give `proved_if`; a refuted `@spec` is not used | `trusted_specs_test.exs` `native_test.exs` `facts_test.exs` | R15 |
| SQ06-T9 | Planted bugs are refuted, or reported as not covered | not built, M7 | R17 |
| SQ06-T10 | All attack laws of R.07 | `attack_test.exs` | R4 R6 R7 R12 |
| SQ06-T11 | Callers that break a `@requires`, one of them inside a `rescue`; contracts that call themselves or each other; claims about a function outside of its `@requires` | `required_test.exs` | R7 R19 R20 |
| SQ06-T12 | A claim that holds without the `@spec` of a callee does not name it; one that needs it does. A function that raises for a value outside of its own `@spec` can still raise | `trusted_specs_test.exs` | R21 R22 |
| SQ06-T13 | A function that is called in two branches, where only one of them keeps its `@requires`; its result breaks its `@spec` in the other one. The twin that keeps it is proved | `required_test.exs` | R23 R24 |
| SQ06-T14 | 18 ways to hand on a function that breaks a `@requires`, and 11 twins that keep it; what library functions give to a function is compared with the real ones; random functions with conditions and their callers, without any runs | `handed_test.exs` `primitives/walks_test.exs` `generated_test.exs` | R7 R23 R24 R25 |
| SQ06-T15 | A false base, a later raise or an omitted pair cannot be proved. The total twin must pass. | `prefix_test.exs` | R26 |
| SQ06-T16 | Reject forged results and malformed steps. A missing transition, a raised call or an incorrect base stays unproved. | `tactic_test.exs` | R27 |
| SQ06-T17 | 14 false laws that rescue, catch or drop what a function does that calls itself and raises, for each input or for one only: none is `proved`, and each one that a run breaks names a function that raises there. Three twins are proved. No function that raises is found to return | `rescued_test.exs` | R28 |

## Sources

- [R.01](../research/R.01-feasibility-on-real-code.md),
  [R.07](../research/R.07-attack-on-the-prototype.md)
