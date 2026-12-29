---
sequent:
  id: "SQ.03"
  title: "Program meaning"
  domain: semantics
  status: implemented
  priority: critical
  created: "2026-12-25"
  updated: "2026-12-29"
  tags: ["semantics", "purity", "primitives", "open-world"]
  depends_on: ["SQ.01", "SQ.02", "R.03", "R.09"]
---

# SQ.03 - Program meaning

## Overview

The evaluator walks through compiled Elixir and computes, for each expression, its value and
the condition under which it does not return. Both are terms over the function's arguments. A
mistake here can make a false claim provable, so there is one rule: model a construct exactly,
or let it be **anything**, and name it.

Two experiments led to that rule. Guessing was wrong: 120 of 223 false laws were "proved"
([R.07](../research/R.07-attack-on-the-prototype.md)). Refusing whatever was not understood was
safe, but left 81% of the pure functions unread
([R.09](../research/R.09-open-world-reading.md)).

## Requirements

### What is not understood

- **SQ03-R1** An unknown syntax node, primitive or library function gives "any value, or does not
  return". It is never skipped and never guessed. The answer names it, with file and line.
- **SQ03-R2** An unknown pure function gives the same answer for the same input. An unknown
  function with effects gives a new answer each time. If it is not known which one it is, effects are
  assumed.
- **SQ03-R3** A library function that receives a function has the effects of that function.
- **SQ03-R4** Where an unknown value meets a rule that depends on its kind, every kind is
  possible. It may be a float, a struct with its own access rules, or an improper list.
- **SQ03-R5** What an unknown part may do is never narrowed by a `@spec` that was not proved. The
  `@spec`s of Elixir's and Erlang's own libraries are the exception, and are on the trusted list.
- **SQ03-R6** "Not known" is never treated as "raises" inside a guard, because a guard that raises
  moves on to the next clause. An unknown guard may be true or false.
- **SQ03-R7** A pattern counts as "does not match" only for kinds that are listed as such. Every
  other pattern may match or not.

### Order and evaluation

- **SQ03-R8** Every value that the program computes is kept, used or not. Dropping one could hide a
  crash. Only a literal or a variable may be dropped. This holds even when the answer is already
  known, as in `validate(n) == :ok`.
- **SQ03-R9** Clause order is kept. A later clause knows that the earlier ones did not match.
- **SQ03-R10** Arguments are evaluated as the VM does: all of them, once, left to right, before the
  call starts. A function passed to a library model runs as often as the real one runs it.
- **SQ03-R11** Effects and failures are kept in one order. An effect depends on everything that was asked
  of the outside world before it. After a point that does not return, nothing later happens, so a
  message sent before a crash differs from one that would have been sent after it.
- **SQ03-R12** Known values are computed. A loop over known data is followed to its end, unless that takes more steps than
  SQ03-R13 allows. Recursion is followed only while it uses up known data.
- **SQ03-R13** Reading a function has a counted budget. Over it, the function counts as unknown, and
  everything learned while reading it is dropped. If that happens to the function that the claim is
  about, the answer is `unknown`, kind `budget`. Nested calls share the allowance of the
  enclosing equation. If they exhaust it, discard the whole expansion. An independent proof
  can still settle the claim. An unresolved claim reports the exhausted budget.

### Names

- **SQ03-R14** Variables are identified by name, context and version, never by name alone.
- **SQ03-R15** Two different functions, atoms, closures or types never share a symbol. Symbols come
  from a table that belongs to one claim. A hash is never an identity.

### Calls

- **SQ03-R16** A callee's result type is never assumed from its `@spec`. It is used after the
  callee's own `@spec` check is `proved`. If that check is `unknown`, the `@spec` becomes a listed
  assumption. If it is `refuted`, it is not used.
- **SQ03-R17** Elixir's library functions are read from their own compiled code, in the version that is
  installed. If that Elixir was installed without debug information, each of them is an unknown part, and
  the answer names it.
- **SQ03-R18** Erlang's library has another compiled form and is not read. Its functions and the VM's
  built-in ones are the **primitives**. Each is modelled by hand, with one definition, or is unknown.
  A model of an Elixir library function may be added for speed or for a sharper answer.
  For `Enum.reduce/2` on a nonempty list with a list tail and a binary function,
  use the head as the starting value in `Enum.reduce/3` on the tail. Preserve
  argument order and failures. Delegate all other inputs to `Enum.reduce/2`.
  In particular, do not introduce a starting value for the empty list.
  For integer bitwise AND and OR, evaluate masks −1, 0 and 1 on either side.
  The low bit of a negative odd integer is 1. Equal operands give the operand.
  Both arguments must still be integers, even when a mask fixes the answer.
  Leave other symbolic masks open.
- **SQ03-R19** A model belongs to one module, name and arity, and that function must exist. It
  accepts only the kinds of values that the real function accepts. For any other argument the
  result is not known.

### Purity

- **SQ03-R20** Purity is decided by an allowed list at every level: primitives, library functions
  and syntax. What is not on the list has effects.
- **SQ03-R21** A function is pure when everything it can reach is on the list. The answer is stored
  only for the function that was asked about, never for one in the middle of a cycle.
- **SQ03-R22** Walking a value with `Enum` is assumed to have no effects of its own. When the value
  is not known to be a list or a map, the answer names this assumption.

### Sites

- **SQ03-R23** Each place that may fail to return is a site. It records the file, the line, and what
  is missing: no clause, no key, a failed match, a wrong kind of argument, or an unknown call.
- **SQ03-R24** A site keeps the condition under which it is reached, so that the engine can be asked
  about one site at a time.

### Meaning of each construct

| Construct | Meaning |
|-----------|---------|
| Integers | Unbounded. `div` and `rem` truncate towards zero. A zero divisor raises. For two products with a common factor it is said how they compare |
| Arithmetic on other numbers | A float, or a raise. Same input, same answer, except for a sum with zero and a division by one (R36) |
| Guards | A failure inside one `when` alternative makes that alternative false. `not` does not change that |
| `and`, `or`, `&&`, `\|\|`, `if` | Short circuit. The right side can fail only when it is reached |
| `case`, `cond`, function clauses | The first match wins. No match raises |
| `with` | A value that does not match goes to `else`, or is returned as it is |
| Lists | `[h \| t]`, also improper ones. `hd([])` raises |
| Tuples | Size and elements |
| Maps | Known key by key. Two maps with the same content are equal. Of a key written twice, the last one counts |
| Structs | Maps with a `:__struct__` key. A pattern checks the name, never the field types |
| Binaries | Literal text, length and identity. A pattern on bytes may match. What it binds has the kind and the range of its segment |
| `for` | Followed when every list in it is known. Otherwise it is the call of `Enum.map/2`, `Enum.flat_map/2` or `Enum.reduce/3` that it stands for. With another `into:` than a list or an empty map, or with a binary to go through, it is not understood |
| Anonymous functions | Known by content, captured values and the place where they are written. Opened when called |
| `try` | The body and the handlers are read. Which kind of failure it was is known for a `throw`, an `exit`, and errors of the VM. `after` always runs. No handler ends a call that runs forever, so a `try` around an unknown call may not return |
| `receive` | A question to the outside world |
| Default arguments, `super` | The small functions that the compiler makes from them |
| `raise`, `throw`, `exit` | Does not return. The kind and the text are not compared |

### Equality and order

- **SQ03-R25** `===`, patterns, pins and repeated variables use exact equality. `1` and `1.0` differ,
  and so do `0.0` and `-0.0`.
- **SQ03-R26** `==` is the same as `===` when one side is known to hold no number anywhere. Otherwise
  `==` on two values that differ is not known.
- **SQ03-R27** `<`, `>`, `min` and `max` are known for two integers. For anything else they are not
  known, but the same input gives the same answer, and no value is smaller than itself.

### Checking the evaluator

- **SQ03-R28** The model and the real function are compared on generated inputs. Where the model is
  exact, both return the same value, or both do not return. Where it has an unknown part, what the
  real function did must be something that the model allows. Calls that raise are compared too, and
  are counted apart.
- **SQ03-R29** A difference between the model and the VM is a mistake in Sequent. It is looked for by the tests, with random programs each
  night, and never during a check. One that is found is repaired before anything else, and the release notes name the answers that
  could have been wrong.
- **SQ03-R30** A generator writes random functions and laws, and compares model and VM on each. It
  covers the rows of the table above and values of every kind that code can write down. Most of its claims
  compare an expression with a changed copy of it, so that the false ones are nearly true. The prover gets
  each claim without any runs, and never proves one that the VM can break. A second kind of random code has
  functions that call themselves, and a third one has functions with a `@requires` and callers that keep it
  only in some branches.

### Details that are easy to get wrong

Each of these was wrong in a prototype, or was tried on the VM because the documentation does not say.

- **SQ03-R31** Two anonymous functions are equal only if they were made at the same place from equal values.
  Equal text at two places is not enough. With `==`, a captured `1` and a captured `1.0` count as equal.
- **SQ03-R32** The order in which a map is walked is known only if the map has at most one key, or if it is small and
  all its keys are integers or binaries. The order of atoms depends on the running VM.
- **SQ03-R33** `%{map | key: value}` evaluates the map, then the new values, and only then fails for a missing key or a
  value that is not a map. `%Struct{value | key: value}` also fails for another struct in Elixir 1.18, and does not
  in later versions. Both are allowed.
- **SQ03-R34** All parts of `<<...>>` are evaluated before it fails.
- **SQ03-R35** `x.name` reads a field of a map and calls a function of a module. `nil`, `true` and `false` are never
  modules, so there it fails.
- **SQ03-R36** The compiler of Erlang leaves out a `0 +` and a division by one when it sees the zero or the one, and knows
  no more of the other value than that it is a number. Then `0 + -0.0` stays `-0.0`, and `div(1.5, 1)` is `1.5` and does not
  raise. Sequent follows what runs, so both results are possible at each such place. For an integer nothing changes. Found by the
  generator, with OTP 27, 28 and 29 ([R.19](../research/R.19-random-claims.md)). OTP 29.2.1 no longer leaves out the zero, but
  still the division. Sequent does not ask for the version, because others may run the code with an older one. One case is
  left out: a claim about a private function that the whole module only ever calls with that zero.

- **SQ03-R37** `Shop.price(x)` only reaches a public function. If `price/1` is private, the call fails, also when it stands in
  `Shop` itself, and also through `&Shop.price/1` and `apply(Shop, :price, [x])`. The compiler only warns. So such a call is
  read as a failure. When two versions are compared, a function that became private has changed for every caller that
  names its module. Found by a review: before, such a call was read as if it worked.

Agreement is evidence about the evaluator, not a proof. The evaluator stays on the trusted list
of [SQ.06](SQ.06-soundness-gates-and-trust.md).

### Protocols

The compiler turns a protocol into code that looks for a module while the program runs. Reading that code says nothing.

- **SQ03-R38** When a protocol belongs to the project, so do all of its implementations, and its functions are read as if they had one
  clause for each: first those for structs, then a clause for every other struct, then those for built-in types, in the order in which the VM
  asks. What is left over fails with `Protocol.UndefinedError`, or goes to the implementation for `Any` when the protocol says
  `@fallback_to_any true`.
- **SQ03-R39** `t()` of such a protocol means every value that has an implementation. The compiler writes `term()` there. Its own type checker
  reads it as we do.
- **SQ03-R40** A protocol of a package or of Elixir can have implementations that nobody here knows. There, only a value that is known to be a
  certain struct leads to a function. So `"#{price}"` is followed for a `price` with the type `Price.t()`.
- **SQ03-R41** While two versions are compared, a call through a protocol is not followed. [SQ13-R26](SQ.13-same-behaviour.md) says what
  happens then.

### Ranges and sets

- **SQ03-R42** `x in low..high`, `Enum.member?/2` and `Enum.count/1` are followed for a range of which only the kind is known. A range answers
  from its three numbers, and nothing has to be walked. A loop over a range is followed only when its bounds are known.
- **SQ03-R43** A `MapSet` is a map from each element to `[]`. Asking for an element, adding one, taking one away and counting are one step on
  that map. The functions for two sets, such as `MapSet.union/2`, are only known by their `@spec`s.

### Things that are new each time

Some functions touch nothing, and still no two of their results are equal. Since Erlang/OTP 28 a compiled expression is a reference, so
`~r/a/ == ~r/a/` is false, and so is `Regex.compile("a") == Regex.compile("a")`.

- **SQ03-R44** `Sequent.Library` names these functions: those that compile an expression or a search pattern, and `String.splitter/3`,
  which does so inside. Whether such a call returns depends on its arguments. Its result is a new value at each call, and two of them are
  never known to be equal. An expression in the code is made in the same way each time that it is reached. The first one that the old
  version makes and the first one that the new version makes count as the same, because nobody could tell if they were swapped.
  This is so for every version of Erlang/OTP, also for those where two expressions can be equal. So a proof stays true after an upgrade.
- **SQ03-R45** Functions such as `Regex.run/2` and `String.replace/3` look only at what an expression matches. Their results are the same for two
  expressions with the same text and options.
- **SQ03-R46** Every other function that is called pure gives equal results for equal arguments. A test runs each of them twice.

- **SQ03-R47** Before Erlang/OTP 28 an expression is a tuple with the bytes of PCRE, and some of them are left to chance: those behind the
  name of a group that is shorter than another one. They take no part when two versions are compared. Otherwise a function would look
  edited because it was compiled again.

- **SQ03-R48** A function that uses an expression returns only if the expression is **bounded**: at each repetition and at each choice the next
  character decides which way to go, or nothing behind it can fail. One repetition may be open, if there is no other one behind it after
  which something can fail. PCRE gives up after ten million steps, which raises an error since Elixir 1.20.5. For an expression that is not
  bounded, that can take 30 characters. A bounded one needs at most 100 steps for each character
  ([R.21](../research/R.21-regular-expressions.md)).

- **SQ03-R49** When a nonempty list is appended to a tail that may be
  improper, leave the result open on that path. This applies to `++` and
  `:lists.append/2`, including constant arguments. Keep the original error
  conditions. An empty prefix still returns the tail. A proper tail still
  allows normal evaluation. OTP can optimise a comparison involving an
  improper append differently from a comparison of the constructed cells
  ([R.19](../research/R.19-random-claims.md)). A generated claim contradicted
  by the running VM counts as wrong even if disabling optimisation changes
  the result.
  For a recursive equation from the project, a normal return is a proper
  list if every clause can only return `[]`, a cell with such a tail or a
  direct call to itself. For a `case`, check every arm. This follows by
  induction on a finite evaluation. It says nothing about termination or
  the elements of the list.

The first of these was found by comparing what is read with what is run, for the whole library. Before, Sequent proved that a function returns `:ok` which in
fact compared two expressions and returned `:error`.

### Short collections with symbolic elements

- **SQ03-R50** In a proof, preserve the elements of a known proper list
  with at most four entries when reading `Enum.map/2`, `Enum.all?/2`,
  `Enum.sum_by/2`, `Map.new/2` and `MapSet.new/2`. For a plain map with
  at most two known keys consider both enumeration orders. Use only a
  known, pure, unary callback. Respect short-circuiting, callback failures
  and duplicate key replacement. If an entry, callback or collection shape
  cannot be read, use the ordinary evaluator.
- **SQ03-R51** For a proper list of at most two elements, `Enum.sort_by/2`
  with a pure unary key function must keep the original order of ties.
  Evaluate each key once. A comparison of pairs compares the second
  component only on a tie. For up to four known elements, `Enum.take/2`
  takes a prefix or, for a negative count, a suffix in the original order.
  Keep all possible lengths for a symbolic integer. A non-integer count
  cannot give a normal result. Decline the expansion on budget exhaustion.
- **SQ03-R52** For `Enum.map_reduce/3`, follow a known pure binary function
  over the lists and plain maps in R50. Each call receives the current
  entry and the preceding accumulator. Keep the output list in traversal
  order. The empty collection leaves the accumulator unchanged. A raise or
  a result other than a pair prevents a normal return, even if the caller
  discards the result. If both branches produce a key-value pair, preserve
  the condition that connects each key with its value. Account for each
  step and keep both map orders.
- **SQ03-R53** For a proper list of up to two elements, follow `Enum.sort/1`
  using Erlang term order. Compare pairs and triples of the same size
  from left to right, including when used as keys in R51. Keep the
  original order on a tie. Fall back to the ordinary call for unsupported
  inputs. Both operations use the existing proof budget and failure gates.

## Always unknown in 0.1

Floats and `/`, processes, time, randomness, module or function names that are only known at run time,
protocols of others for a value that is not a known struct, `Stream`, `Enum` on anything but lists, known maps, ranges and
sets, `String` functions that work on characters, and which texts a regular expression matches.

### Calls with literal arguments

`Sequent.Eval.ConstantFolding` may run a library call through `Sequent.Runner` when its arguments
are literals, the function is on the purity allowlist and the result does not depend on a compiler
rewrite (SQ03-R36). A VM error counts as a failure of the call. If the evaluator cannot fold a
call, it continues with the usual models and compiled clauses. It must keep that distinction
when a work limit is reached.

- **SQ03-R54** A call is folded only if the module exports the function. `apply/3` cannot reach a
  private function (SQ03-R37), and the error that it gives says nothing about the function. While the
  code of the library is read, its private functions are called with literals too. Such a call is
  read from its clauses. Found by the generator: before, `List.insert_at([x], 1, "a")` was read as a
  failure. The library promises that this function returns, and from the two together any claim
  followed.

### Positions in a tuple

- **SQ03-R55** `:lists.keyfind/3` and `:lists.keymember/3` look at the position before they look at the
  list. A position that is no integer or is below 1 is an error, also for an empty list. A position
  beyond the end of a tuple is none, and that tuple does not match. The largest position that the VM
  takes depends on its word size, so beyond 2^27 - 1 it is not known whether the call returns. With a
  position that is accepted, the call fails only at the end of an improper list.

### Functions that Erlang calls

- **SQ03-R56** `:lists.map/2`, `:lists.foreach/2`, `:lists.flatmap/2`, `:lists.filter/2`, `:lists.any/2`,
  `:lists.all/2`, `:lists.foldl/3` and `:lists.foldr/3` fail when they do not get a function that takes the
  right number of arguments, also for an empty list. `Enum.map/2`, `Enum.each/2`, `Enum.reduce/2` and
  `Enum.reduce/3` leave a list to them, and so they do the same. Other functions of `Enum` only fail when they
  call it. `:lists.filter/2`, `:lists.any/2` and `:lists.all/2` also fail when a test gives anything but `true`
  or `false`, at the first element for which that happens. The ones of `Enum` take any value.

## How many primitives

In the survey of [R.08](../research/R.08-where-it-helps.md), pure code used 783 different library
functions. Below them are 472 primitives, in Erlang's library and in the VM:

| Primitives modelled | Pure functions whose library calls are all covered |
|--------------------:|---------------------------------------------------:|
| 80 | 80.3% |
| 120 | 90.7% |
| 200 | 97.8% |

114 functions have a model written by hand. For 86 that go through a list or a map, a table says what they hand on to a function that they are
given, and when they fail. Both are compared with the real functions on awkward values. So we are above the second row.

## Testing strategy

| Test | Verifies | Where | Covers |
|------|----------|-------|--------|
| SQ03-T1 | One true and one false law for each row of the construct table, without random runs | `laws_test.exs` | R7 R8 R9 R10 |
| SQ03-T2 | Each unknown part is named with file and line | `parts_test.exs` | R1 R23 |
| SQ03-T3 | For each unknown part: a claim that would hold only if it were harmless is not proved | `parts_test.exs` | R1 R4 R6 R27 |
| SQ03-T4 | The same effect twice, in another order, in one branch only, and before or after a line that can raise | `laws_test.exs` `eval_test.exs` | R2 R3 R11 |
| SQ03-T5 | `Enum.each/2` with a function that sends a message is not pure | `purity_test.exs` `eval_test.exs` | R3 R20 |
| SQ03-T6 | A project function with a false `@spec` never helps a proof | `trusted_specs_test.exs` `facts_test.exs` | R5 R16 |
| SQ03-T7 | A loop of 100 steps over known data is proved, one of 1,000 is over the budget and says so. One over an open list is not followed | `parts_test.exs` `laws_test.exs` | R12 |
| SQ03-T8 | A function over the budget leaves no trace in the problem | `parts_test.exs` | R13 |
| SQ03-T9 | Two variables, two closures, and an atom and a function with the same text | `state_test.exs` `parts_test.exs` | R14 R15 |
| SQ03-T10 | The exceptions on the list are derived again from the installed library. A function of a module without its code is an unknown part, and named | `library_test.exs` `parts_test.exs` | R17 |
| SQ03-T11 | Each primitive against the real one: empty, negative, out of range, duplicate, first, last, wrong kind. Each argument is hidden, known, or known only by its shape | `primitives_test.exs` `models_test.exs` | R18 R19 |
| SQ03-T12 | Purity of two functions that call each other, asked in both orders | `purity_test.exs` | R21 |
| SQ03-T13 | `Enum.map/2` on a value of unknown origin names the assumption | `parts_test.exs` | R22 |
| SQ03-T14 | Two sites in one function are reported apart, and only the reachable one | `sweep_test.exs` `report_test.exs` | R24 |
| SQ03-T15 | `1` and `1.0`, `0.0` and `-0.0`, alone and inside lists and maps | `laws_test.exs` | R25 R26 |
| SQ03-T16 | Every function of the standard library that touches nothing, about 580 of them: the real result is put in place of the unknown one, and nothing that was read contradicts it. A result that is wrong on purpose would be noticed in more than half of the calls | `reading_test.exs` `bench/reading.exs` | R28 |
| SQ03-T17 | The tests that compare fail with the call and with both results. The generator prints the code and the seed | `generated_test.exs` `reading_test.exs` | R29 |
| SQ03-T18 | The generator: the same seeds on each change, new ones in the long checks. No false claim is proved, no claim is read differently from the VM, and a third of all claims is proved | `generated_test.exs` `bench/generated.exs` | R28 R30 |
| SQ03-T19 | The 234 attack laws of R.07, without random runs and with them | `attack_test.exs` | R1 R7 R8 R10 R15 R19 R26 |
| SQ03-T20 | One small function for each detail, run with 60 values, together with what it asked of the outside world | `eval_test.exs` | R31 R32 R33 R34 R35 |
| SQ03-T21 | Sums with a zero and divisions by one: next to the operator, by a condition, and in a function that is called from elsewhere | `laws_test.exs` `generated_test.exs` | R36 |
| SQ03-T22 | A private function called by its short name, by its full name, through `&` and through `apply`, compared with the VM. Two versions, of which the second makes a function private: every caller from outside is found | `eval_test.exs` `against_test.exs` | R37 |
| SQ03-T23 | Two protocols of the project, with and without `Any`, called with 27 kinds of values: maps with an odd `__struct__`, structs without an implementation, derived ones. Fourteen laws about them, six of them false. The same protocol as part of a package, and in two versions | `protocols_test.exs` | R38 R39 R40 R41 |
| SQ03-T24 | Ranges with every pair of small bounds and every small step, and sets, of which only the kind is known: the answers are those of the real ones. Twenty laws, seven of them false | `primitives/members_test.exs` | R42 R43 |
| SQ03-T25 | Each function that is called pure, twice with the same arguments. Those that look only at matches, with two expressions for one text. Eleven false claims that two expressions are equal, and six true ones about what they match, also in two versions | `new_things_test.exs` | R44 R45 R46 |
| SQ03-T26 | One module with names of different length in an expression, compiled ten times: nothing is edited | `new_things_test.exs` `primitives/patterns_test.exs` | R47 |
| SQ03-T27 | 6,000 random expressions with hard texts, where PCRE is told to stop after 100 steps for each character: no bounded one is stopped. Ten expressions that are known to be bad are not bounded, and a text shows it. A function that uses one is proved only under the condition that the call returns | `primitives/steps_test.exs` `bench/expressions.exs` | R48 |
| SQ03-T28 | A call with a known result, a VM error, a symbolic argument, a call outside the allowlist and compiler-sensitive arithmetic | `eval/constant_folding_test.exs` | R12 R13 R20 R36 |
| SQ03-T29 | Compare an improper append with explicit cells without sampling. Keep the proper and empty-prefix twins. Count optimiser-dependent false proofs as failures. | `eval/append_test.exs` | R49 |
| SQ03-T30 | Start a fold with the first element. Compare calls, failures and empty inputs with the library. Keep an absorbing value and catch a reducer that loses it. | `models_test.exs` `eval/reduce_test.exs` | R18 R19 |
| SQ03-T31 | Compare masks with the VM on negative and large integers. Reject a signed remainder for odd negatives and an absorbing mask on a float. | `eval/masks_test.exs` | R18 R19 |
| SQ03-T32 | Preserve fixed entries, check both map orders, a hidden raise and duplicate keys. | `eval/collections_test.exs` | R50 |
| SQ03-T33 | Ordered pairs, equal keys, negative counts, wrong types and a failing mapper. | `eval/collections_test.exs` | R51 |
| SQ03-T34 | Check empty input, accumulator order, invalid callback returns, failures and improper tails. | `eval/collections_test.exs` | R52 |
| SQ03-T35 | Sort map outputs and distinguish the second and third fields of a triple. | `eval/collections_test.exs` | R53 |
| SQ03-T36 | A private function of the library is not folded, and a false law about `List.insert_at/3` with its true twin is asked without sampling. Every function of the library is read with known arguments and compared with the VM | `eval/constant_folding_test.exs` `laws_test.exs` `reading_test.exs` | R54 |
| SQ03-T37 | Both functions against the VM: positions of every kind and size with empty, proper and improper lists | `primitives/lists_test.exs` `laws_test.exs` | R55 |
| SQ03-T38 | These functions and five that only fail when they call, with functions of the right and the wrong arity, other values, and tests that give no boolean, against the VM. False laws with their true twins | `primitives/lists_test.exs` `laws_test.exs` | R56 |

## Sources

- [R.03](../research/R.03-elixir-semantics-and-compiler-hooks.md),
  [R.07](../research/R.07-attack-on-the-prototype.md),
  [R.09](../research/R.09-open-world-reading.md)
