---
sequent:
  id: "SQ.04"
  title: "Values, types and problems"
  domain: semantics
  status: implemented
  priority: critical
  created: "2026-12-25"
  updated: "2026-12-27"
  tags: ["values", "types", "smt"]
  depends_on: ["SQ.03", "R.09", "R.13"]
---

# SQ.04 - Values, types and problems

## Overview

This spec defines how an Elixir value looks to the engine, how a `@spec` becomes an assumption
or a goal, and what the text of one question contains.

There is one kind of value for everything. An earlier plan had a second, typed form for
induction, and the first question of M3 would have been how the two share a problem. An
experiment settled it: induction works directly on the open form
([R.13](../research/R.13-induction-on-open-values.md)). So the typed form is gone.

## Values

| Case | Holds | Elixir |
|------|-------|--------|
| Integer | A number without limits | `42` |
| Atom | An identity | `:ok`, `true`, `nil` |
| Binary | An identity, and a length | `"abc"` |
| Empty list | Nothing | `[]` |
| List cell | Head and tail | `[1, 2]`, `[1 \| :x]` |
| Tuple | Its elements in order | `{:ok, 1}` |
| Map | An identity, and a content from keys to values | `%{a: 1}`, structs |
| Other | An identity and a kind: float, process id, function, reference, port, bitstring | `1.5`, `<<1::3>>` |

### Requirements on values

- **SQ04-R1** Every Elixir value has exactly one of these forms. The forms do not overlap.
- **SQ04-R2** Two maps are equal when their contents are equal. A struct is a map with a
  `:__struct__` key.
- **SQ04-R3** Two literals get the same identity only if `===` says that they are equal.
- **SQ04-R4** Atoms and all identities are open sets. A value is never assumed to be one of those that
  appear in the code.
- **SQ04-R5** A value of the case "other" is carried and compared, never opened. Its kind decides the
  type tests, such as `is_float/1`. The engine knows that a value has one kind only. It is not told that there are no more
  kinds than these, so code that relies on having tested for all of them stays open.
- **SQ04-R6** What is known about a value is kept beside it: a literal, a tuple's elements, the known
  fields of a map. A question that this already answers never reaches the engine.

## Types

A `@spec` is used in two ways, and they have opposite needs. For arguments it is an
**assumption**. If a part cannot be read, it is left out. That makes the assumption weaker, which
can cost a proof and cannot create one. For a result it is a **goal**. If a part cannot be read,
it counts as not met. That makes the goal stronger, which again can only cost a proof.

- **SQ04-R7** As an assumption, a type may be read as wider than it is, never as narrower.
- **SQ04-R8** As a goal, a type may be read as narrower than it is, never as wider. If the proof then
  fails, the answer is `unknown`, kind `not_checkable`, and it names the parts that were not read. A result
  `:ok` keeps the type `:ok | hidden()`, whatever `hidden()` is.
- **SQ04-R9** A type that is narrower than its base, such as `pos_integer()`, `0..5` or a struct
  field, is a condition. Every range and every alternative of a union is kept.
- **SQ04-R10** A type whose values have no greatest depth, such as a list or a tree, gets a name: an
  unknown yes-or-no function that means "has this type". For each value that the program takes
  apart or builds, two facts are added. A value of the type has parts that fit, and a value whose
  parts fit has the type. Both are true of the real type, so they can be used as assumptions and
  in goals. Two types share a name only if they are the same type, and a limit or an argument
  that differs far inside is a difference.
- **SQ04-R11** A map type whose keys are all strings or integers is never a struct. `map()` may be one. A type
  with named keys, such as `%{name: String.t()}`, says that these keys are there and that their values fit. Other
  keys are allowed, as an assumption and as a goal, because Elixir code rarely means to forbid them.
- **SQ04-R12** All clauses of a `@spec` count. As an assumption, each argument may have the type of any
  clause. As a goal, the result is checked against the clauses that the arguments fit.
- **SQ04-R13** A type variable without a bound is "anything" as an assumption, and not met as a goal. With a
  bound, the bound is used. `rev([a]) :: [a]` does not say that a list of integers gives a list of integers, and
  a function that adds an element of its own can keep it. Where a call needs the stronger reading, it is a claim
  of its own: `rev/1` keeps the `@spec` that has `integer()` in place of `a`. It is settled like any other
  `@spec`, and named in the answer when it cannot be.
- **SQ04-R14** Named types are followed to their definition, also in other modules. A type that is not
  found, or that is `@opaque` in another module, is "anything" as an assumption, and not met as a
  goal. At most 200 parts of a type are read for one value. What is left over counts as not read.
- **SQ04-R15** `String.t()` and `binary()` are both "a binary". Valid UTF-8 is never assumed.
  `bitstring()` is wider than `binary()`.
- **SQ04-R16** All types pass through one internal form, filled from `@spec`. The signatures that newer
  compilers infer can fill the same form later.

## Problems

A problem is the text of one question to the engine.

- **SQ04-R17** It holds only the definitions and facts that the goal can reach. Leaving out a fact can
  lose a proof, never create one. Leaving out a part of the goal, or a condition for not returning,
  is an error in Sequent.
- **SQ04-R18** It holds generated symbols and integers only. No name, atom or string from the user's
  code is ever written into it.
- **SQ04-R19** The same claim gives the same text, in every run and every process. Symbols are numbered
  in the order in which they are needed.
- **SQ04-R20** Each symbol keeps its source name and position on Sequent's side, so that messages can
  use them.

### What the standard library says about itself

- **SQ04-R21** The `@spec` of a library function is believed about its result, for arguments that are known to fit. A list in
  `Sequent.Library` names the few that are wrong, and those that are wrong for one value: `String.replace("", "", <<255>>, [])`
  returns an error and no text.
- **SQ04-R22** By the letter, `Enumerable.t()` is any term. But `Enum.drop([1 | 2], 1)` is `2` and no list, and
  `Enum.count(fn _, _ -> :a end)` is `:a`. So it is read as what it means: something that the functions of `Enum` can go through. A
  proper list and a map are that. Anything else, such as a stream, only counts if a `@spec` says so. A function that goes through a
  whole list raises at the end of an improper one, so there any list will do.
- **SQ04-R23** A library function with a default argument has no `@spec` for the short form. It is read as the call of the long
  form that it is. Messages name the form that stands in the code.
- **SQ04-R24** A `@spec` does not say that a function returns: `String.to_integer/1` takes any text and raises for most of them.
  `Sequent.Returning` lists library functions that do return for all arguments that fit, such as `String.trim/1` and `self/0`. Where the
  `@spec` allows too much, the list has a narrower one: `String.replace/3` returns if the pattern is a text that is not empty. A
  function that is given another function, or anything with code of its own, is not on the list. What is missing there costs a condition
  in an answer, and no more.
- **SQ04-R25** A library function that goes through a list, such as `Enum.map/2`, is not read. `Sequent.Primitives.Walks` says what it does
  with **one** element, which gets a name and is otherwise unknown. What is proved for that one holds for all.
  - It fails only if the collection is no proper list and no map, if a given function takes the wrong number of arguments, or if a
    given function fails for one element or returns something that is not allowed, such as a number as an order. Some also fail
    for an empty list.
  - Each element of `Enum.filter(list, test)` is one of `list` for which `test` was true. `Enum.max(list)` is an element of `list`.
  - If a start value has a type, and each step keeps it, then the result of `Enum.reduce/3` has it. This is tried for the type that the
    function being read declares for its own result, and for the kind of the start value. A sum is a reduction that adds.

- **SQ04-R26** `Sequent.Primitives.Patterns` says what `Regex` and `String` do with an expression that stands in the code. Without the
  modifier `u` they return for every binary. With it they raise for a broken text, so there a condition stays. `Regex.run/2` gives `nil`
  or one text for each group, `Regex.named_captures/2` gives `nil` or a map with the names. PCRE leaves out groups at the end that took
  no part, so a list has a known length only if each group has to take part. An expression that is made while the program runs is not
  understood.
- **SQ04-R27** A list type means a list that ends in `[]`. `iodata()`, `iolist()` and the types with `improper_list` in their name also
  have lists that end in something else, such as `["a" | "b"]`. For a function that takes one of these, that end is an input like any other:
  `length/1` raises for it.

### Functions

- **SQ04-R28** `(a -> b)` is a function with one argument. Whenever it gets an `a` and returns, it returns a `b`. The type does not say that
  the function returns, or that it has no effects.
  - As a goal, a function whose code is at hand is read once: for an argument that can be any `a`, and at any moment, so whatever
    the outside world was asked before is unknown. For a function without code the type has to be known from where it came. If it
    is not, this part of the type is named as not checked.
  - As an assumption, it says what `f.(x)` gives if `x` fits.
  - A run only counts the arguments of a function that comes back. It does not call it.
  - The `@spec`s of the libraries are read more loosely, since they say what a function should give and not what they need:
    `Enum.sort/2` works with an order that returns `1`. There only the number of arguments counts.
  - A law that is used as a fact needs more than the type, because its variables always return (SQ02-R20). So the function has to be pure, and
    to return for every `a`.

### Structs of the standard library

- **SQ04-R29** Some structs of the standard library obey rules that their type does not state: `month: 13` fits `Date.t()`, and `MapSet.t()`
  has a field that can be anything. A program that uses the library as it is meant to be used never has such a value.
  - No example is ever made of one. When the engine finds `~D[2023-02-29]`, another date is tried in its place.
  - `MapSet.t(a)` means what `MapSet` makes: a map from each element to `[]`. Proofs rely on it. Whoever writes `%MapSet{map: :a}` by
    hand is outside of what is claimed.
  - The other rules are not assumed. A proof that needs a month to be at most 12 has to get that from the code or from a `@requires`.

A small claim, `abs(n) >= 0` for an integer `n`, becomes roughly this:

```text
(declare-const x1 V)
(assert ((_ is I) x1))
(define-fun x2 () V (I (ite (< (i x1) 0) (- (i x1)) (i x1))))
(assert (not (>= (i x2) 0)))
(check-sat)
```

"No solution" means that the claim holds.

## Testing strategy

| Test | Verifies | Where | Covers |
|------|----------|-------|--------|
| SQ04-T1 | A value of each kind, round trip: the model of a literal says true to its own type tests and false to all others | `types_test.exs` `state_test.exs` | R1 R5 |
| SQ04-T2 | Maps built in another order are equal; a struct and a map with the same fields are not | `laws_test.exs` `state_test.exs` | R2 |
| SQ04-T3 | Literals that are `==` but not `===` | `laws_test.exs` | R3 |
| SQ04-T4 | "The atom is `:a` or `:b`" is not provable for `atom()` | `types_test.exs` | R4 |
| SQ04-T5 | Claims about known values are proved without one question to the engine | `claim_test.exs` | R6 |
| SQ04-T6 | Each form of type as an assumption: every value that is made up for the type satisfies it | `types_test.exs` | R7 R11 R13 R14 R15 |
| SQ04-T7 | Each form of type as a goal: a function that breaks it slightly is never proved to keep it | `types_test.exs` | R8 R9 R10 R12 R14 R15 |
| SQ04-T8 | Functions on lists and trees that break their type at one place, some of them far inside, and twins that do not | `shapes_test.exs` | R10 R14 |
| SQ04-T9 | Five types, once from a `@spec` and once as a form: the same questions, letter by letter, and the same answers | `types_test.exs` | R16 |
| SQ04-T10 | A question keeps reachable definitions and facts in order, including facts linked through a named condition. Unreachable arithmetic cannot trigger a second question | `problem_test.exs` | R17 |
| SQ04-T11 | Atoms, strings, function and variable names made of engine syntax | `laws_test.exs` `state_test.exs` | R18 |
| SQ04-T12 | Equal text from two processes and two VMs | `repeat_test.exs` | R19 |
| SQ04-T13 | No generated symbol appears in any message | `answers_test.exs` `message_test.exs` | R20 |
| SQ04-T14 | Every library function on odd arguments that fit its `@spec`: improper lists, `-0.0`, broken texts and structs, functions that return any of these. About 160,000 calls that return | `stdlib_specs_test.exs` | R21 R22 |
| SQ04-T15 | From a project that uses the library: what is true about 18 results is proved, and what is not about 8 others never is | `library_specs_test.exs` | R21 R22 R23 |
| SQ04-T16 | Every function on that list with random arguments and with odd ones: numbers beyond the range of a float, broken texts, texts that nearly are a date or an address. About 60,000 calls, and all of them return. Ten callers are proved without a condition, and eight whose arguments may not fit are not | `returning_test.exs` | R24 |
| SQ04-T17 | Ordinary functions on lists: what is true about 45 of them is proved, and nothing false about 42 twins is. Runs show that each twin breaks its claim. What the library gives to a function, and when it fails, is compared with the real calls | `primitives/walks_test.exs` | R25 |
| SQ04-T18 | Random pipelines of such functions, asked without any runs and then run: the same seeds on each change, new ones in the long checks | `generated_test.exs` `bench/generated.exs` | R25 |
| SQ04-T19 | Functions as an argument, in a field, as a result and in a law: what is true about 20 of them is proved, and 17 twins that differ in one place are not | `function_types_test.exs` | R28 |
| SQ04-T20 | Laws that only fail for a date, time, range or set that no program has: never refuted with one. Laws about sets with a true and a false twin, and each function of `MapSet` that is read, compared with the real one | `candidate_test.exs` `primitives/members_test.exs` | R29 |
| SQ04-T21 | Random expressions on ordinary and broken texts, compared with what is said about them. Nine callers are proved, and five that overlook a case are refuted | `primitives/patterns_test.exs` | R26 |
| SQ04-T22 | Ten functions that handle the end of such a list, ten that forget it or return something else, and the values that the VM takes as `iodata()` | `improper_test.exs` | R27 |

## Sources

- [R.03](../research/R.03-elixir-semantics-and-compiler-hooks.md),
  [R.09](../research/R.09-open-world-reading.md),
  [R.13](../research/R.13-induction-on-open-values.md)
