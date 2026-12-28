---
sequent:
  id: "SQ.05"
  title: "Proof search"
  domain: prover
  status: implemented
  priority: critical
  created: "2026-12-25"
  updated: "2026-12-28"
  tags: ["induction", "budgets", "facts", "refutation"]
  depends_on: ["SQ.03", "SQ.04", "SQ.06", "R.01", "R.02", "R.13", "R.15"]
---

# SQ.05 - Proof search

## Overview

Sequent decides the shape of a proof. The engine only closes the small cases that are left. This
keeps the search short, ordered and repeatable.

Most questions need no search. "Never raises", "same as before" and questions about rules are
one case or a few, without induction. Induction is for contracts and laws about loops, and comes
with M3.

## Steps

```mermaid
sequenceDiagram
    participant S as Search
    participant VM as Elixir VM
    participant E as cvc5
    S->>VM: random allowed inputs
    alt an input fails
        VM-->>S: refuted, with a smaller input
    else none fails
        S->>E: the claim as one case
        E-->>S: closed, open, or an example
        S->>VM: run the example
        loop fixed list of inductions, small budget first
            S->>E: each case
            E-->>S: closed or open
        end
        opt still open
            S->>VM: small expressions, to find equations
            S->>E: each equation, as a claim of its own
            S->>E: the claim again, with those that were proved
        end
        S->>E: once more, with a proof, for each closed case
    end
```

## Defaults

| Setting | First value |
|---------|-------------|
| Random inputs for each claim | 400 |
| Limit for one call of user code | 1,000,000 reductions, 64 MB, a result of 500,000 words |
| The second VM counts as blocked | no answer for 5 seconds |
| Engine budget, small then large | 200,000 then 2,000,000 counted steps |
| Length up to which open list claims are tried | 4 |
| Facts: functions, parts of an expression, random inputs | 5, 7, then 40 and 200 more |
| Facts: counted steps for each question, questions for each claim | 50,000, then 600 |
| Facts: limit for one call, and how often a function may reach it | 5,000 reductions, 3 times |

These values are part of every key ([SQ.08](SQ.08-incremental-checking-and-receipts.md)). Each
is a constant in the module that uses it. A change to one is a change to this table.

## Requirements

### Refuting

- **SQ05-R1** Real inputs come first. They are drawn from a seed made from the claim. The generator
  follows the `@spec`, `@requires`, `@example`, and the literals found in the code. A quarter of the inputs have only
  the numbers 0 to 3 where the types allow it, because random numbers are hardly ever equal.
- **SQ05-R2** Each call runs in its own process with a memory limit and a reduction limit. The VM
  counts reductions, so a busy machine does not change the answer. Reductions are read while the call
  runs, and once more when it ends. A call that ends just over the limit is therefore treated like
  one that was stopped. One native call can work for long without counting reductions, so a clock guards
  against that. It runs only while the call is working, and not while it waits for its turn or for a module to load.
- **SQ05-R3** A call over a limit is counted as "did not return in time". It is not a failure, and it
  does not refute a claim.
- **SQ05-R4** Only pure functions are run ([SQ.03](SQ.03-program-meaning.md)).
- **SQ05-R5** A failing input is made smaller before it is shown. The smaller one fails too.
- **SQ05-R6** Inputs that fail `@requires` are not counted. The report gives the number that passed,
  and how many calls returned. When none did, it does not say that any passed.
- **SQ05-R7** When a claim stays open, the engine is asked for arguments with which it could fail. They are a hint
  and are run on the real code. Only when that run fails is the claim `refuted`. Otherwise nothing changes, because the engine
  knows less than the VM and may have made up what a call returns.

### Closing cases

- **SQ05-R8** Budgets count engine steps. The ladder is the same for every claim: the small budget, then the large one.
  When two unknown numbers are multiplied or divided, a simpler question comes before both. In it, the result is
  just some number, the same for the same operands. What holds for every such number holds for the right one, so
  this can lose a proof but never make one.
  The large budget is used until it was in vain once for a function. After three questions about a
  function that ran out of steps, the rest is not asked. The count starts at zero for each
  function, so an answer does not depend on what was asked before.
- **SQ05-R9** When the counted budget runs out, the case is open and the kind is `budget`. When the
  time guard fires, the answer is `aborted`, kind `guard`. The two are never mixed.
- **SQ05-R10** A recursive function is given to the engine as an equation for one call. There is one
  where an argument has a known shape, and one for each call on a variable of the claim. The engine
  never unfolds a function on its own, and no question has a quantifier.
  A `@requires` that calls such a function gets the equation for the arguments and for those of each
  smaller call, because the condition has to hold there too.
- **SQ05-R11** Functions that do not recurse are opened before the search starts.
- **SQ05-R12** A call is opened to the callee's body. Its contract is used instead only when the callee
  is `@trusted`, or when the contract is `proved` and the body alone was not enough. The answer keeps a list of all
  contracts that it used. `--explain` and the JSON output show it.

### Inductions

- **SQ05-R13** The list is fixed, in this order:
  1. no induction;
  2. along one function of the claim. Only those variables are taken apart on which that function decides what to
     do. The claim is given for the values with which the functions in it call themselves. At most four functions
     are followed like this, one after the other;
  3. all variables taken apart together;
  4. steps 2 and 3 again, with the parts of those values looked at too;
  5. prefix induction for eligible laws (SQ05-R25), before the search for facts.
- **SQ05-R14** When two functions change different variables, the claim is also given with both changes
  made. At most eight instances are given, all in one question, and those that take a variable apart come first. There is one question for each
  measure of SQ06-R2. Measures that are seen to get smaller come first, such as `n` when the next call has `n - 1`. When no function calls itself with a smaller value, looking at each shape of
  the variables can be enough. Then nothing is given, and no measure is needed.
- **SQ05-R15** A smaller instance says all of the claim: that the calls return, and that the result is
  right. It holds only under the conditions of SQ06-R3.

### Facts

- **SQ05-R16** A fact is used only after it was proved in the same run, or was loaded under a matching
  key. The claim that uses it leans on everything that its proof leans on, and is `proved` only when each fact
  that it used has a certificate, those behind other facts included.
- **SQ05-R17** Facts are equations between small expressions, built from the functions that the claim is about. They are found by
  running those functions with inputs from a fixed seed, so each run of the tool finds the same ones. A fact
  is said to the engine only for values that stand in the question. The engine never gets a sentence about all
  values ([R.15](../research/R.15-facts-found-by-running.md)). Functions of the library that stand in many claims take part,
  such as `++`, `length/1` and `Enum.reverse/1`. An equation has to pass all runs before it can push out others that are special
  cases of it.
- **SQ05-R18** A law can use another one of its module when it names it: `uses: [:other]`. The order in the file does
  not matter. A law that uses itself, directly or through others, does not compile. A named law is checked too, also when nobody
  asked about it. If it has no proof, the answer leans on it and says so. If it failed for a real input, there is no answer.
  A use is recognised by a call of a recursive function that mentions all variables of the named law. If it has no such call, the answer
  says that naming it was of no use. Named laws are part of the key.

### Open claims

- **SQ05-R19** A claim about lists that stays open is tried for all short lists, whatever their elements are: up to four elements for one list, three
  for two lists, two for three. Nothing that was not proved is used. The answer is still `unknown`, with the remark that the claim is proved as long as no
  list has more elements than that. At the first length for which it fails, the engine names the elements, and the
  real code is run with them. There is no remark when no list matters for the claim.
- **SQ05-R20** The same claim gives the same verdict and the same strategy when functions or arguments
  are renamed or reordered.
- **SQ05-R21** A claim that ends in `==` is first tried with `===`. Identical values are equal, so this
  proves more, and everything that is computed from identical values is identical too.

### Arguments from the engine

- **SQ05-R22** When fewer than 20 random inputs pass `@requires`, the engine is asked for the missing ones. They count only
  if the real condition lets them pass.
- **SQ05-R23** Values of the engine are made into values of Elixir: a joined text from its parts, and any other
  text from letters of the right number. A part that does not fit its type is replaced by one that does, giving up as little
  as possible. Arguments that do not certainly fit the `@spec` in the end are not run.

### Code that cannot be stopped

- **SQ05-R24** One call can never hold up a run. Parts of a value can be shared: after `t = {t, t}`, done sixty times, a value takes a few
  lines of memory, but copying or comparing it takes longer than anybody lives, in one native operation that the VM cannot stop. So a
  result is counted as if nothing were shared before it is copied. For a comparison inside the code itself there is only one way out: the
  second VM is ended from outside. A new one starts, and the work that was going on is done once more, one piece at a time. The
  piece that blocks the VM again counts as a call over the limit.

### Prefix induction

- **SQ05-R25** For a law with one proper list argument, no precondition and no
  named lemmas, try a stronger invariant. Accept only a list that includes the
  empty list and whose element type is one literal or a flat union of at most
  six literal atoms or integers. Decline the entire attempt if any alternative
  is unsupported. For a law `P`, prove `P(xs)` together with `P([a | xs])`
  for every allowed `a`. Check the base and step together as in SQ06-R26.
  Spend at most 18,000 evaluator steps and use the existing solver budget and
  certificate policy. If the check cannot finish or fails, keep the previous
  open result and continue the usual search. Never infer a counterexample
  from failure of the stronger claim.

### Custom tactics

- **SQ05-R26** After ordinary induction and the default prefix proof leave a
  law open, try its proposals in declaration order. Accept at most four
  steps in total. `{:induct, {positions, depth}}` names distinct one-based
  argument positions and depth one or two. Use the existing induction
  procedure, including its type, measure, return and certificate checks.
  `{:prefixes, words}` proposes at most six nonempty words of up to four
  literal atoms or integers each. Keep the eligibility and budgets of
  SQ05-R25 and use SQ06-R27. A proposal that fails or does not apply
  leaves the original search available. Stop at the first successful proof.

## Evidence

Changes to the first prototype, and their effect on 86 public induction problems:

| Change | Proved | Slowest proof |
|--------|-------:|--------------:|
| Engine unfolds functions itself | 52 | 5,241 ms |
| One equation per clause shape | 54 | 50 ms |
| Common facts, more generalisation | 61 | 141 ms |

The second row matters most, because it removed the slow proofs. These runs used Z3. On cvc5,
stating the shapes of variables raised the same set from 46 to 62
([R.04](../research/R.04-engine-choice.md)). That prototype used typed values.

The library reads values without static types. On the same set it proves 65 without facts and 76 with them, and on a
second one 26 and 62 of 74. [R.15](../research/R.15-facts-found-by-running.md) has the steps in between.

## Known gaps, in order of value

| Gap | Example | Where |
|-----|---------|-------|
| Finding facts with a condition | Sorting: `insert(x, xs)` is sorted if `xs` is. A developer can name it with `uses:` | M7 |
| Facts about library functions, and about functions that are arguments | `Enum.map(f, Enum.reverse(xs))` | M3 |
| Two calls that split the same tree | `flat(mirror(t)) == rev(flat(t))` | M7 |
| Generalising accumulators and constants | A sum with a running total | M7 |
| The bytes of a binary | A frame is read back as it was written | M7 |
| Two unknown factors | Digits in any base | Later; hints from [SQ.10](SQ.10-model-assisted-hints.md) |

## Testing strategy

| Test | Verifies | Where | Covers |
|------|----------|-------|--------|
| SQ05-T1 | Same inputs from the same claim in two VMs; a literal in a guard is drawn | `repeat_test.exs` `generate_test.exs` | R1 |
| SQ05-T2 | Calls that loop, fill memory, and end just over the limit, on a quiet and on a busy machine | `runner_test.exs` | R2 R3 |
| SQ05-T3 | A function with an effect is never run | `trial_test.exs` | R4 |
| SQ05-T4 | A planted bug is shown with a small input; the counts in the report are right | `trial_test.exs` `report_test.exs` | R5 R6 |
| SQ05-T5 | Rare failures are found; an engine that makes things up never causes `refuted` | `candidate_test.exs` | R7 |
| SQ05-T6 | A tiny budget gives `budget`; a fake engine that hangs gives `guard`; the simpler question never proves what the full one does not | `trouble_test.exs` `problem_test.exs` | R8 R9 |
| SQ05-T7 | A function that calls itself with the same arguments does not hang the search | `parts_test.exs` `loops_test.exs` | R10 R11 |
| SQ05-T8 | A verdict that used a contract lists it. When the contract is broken, the law that needs it is not proved | `promises_test.exs` `report_test.exs` | R12 |
| SQ05-T9 | One claim for each kind of induction, and one for each that must not be offered | `induction_test.exs` | R13 R14 |
| SQ05-T10 | A false law whose smaller instance does not return is not proved | `loops_test.exs` `induction_test.exs` | R15 |
| SQ05-T11 | A false fact on the list is never used; two laws that name each other are refused | `facts_test.exs` `lemmas_test.exs` | R16 R17 R18 |
| SQ05-T12 | A claim that fails first at length 5 is `unknown`, never `proved`; one that fails for a short list is refuted with it | `short_test.exs` | R19 |
| SQ05-T13 | The claims, the laws about loops and the edits have the same verdicts with other names and in another order | `renamed_test.exs` | R20 |
| SQ05-T14 | `==` with floats is not taken for `===`; a law that ends in `==` is proved by induction | `facts_test.exs` `laws_test.exs` | R21 |
| SQ05-T15 | A narrow `@requires` gets 20 inputs, and a false `@ensures` behind it is refuted | `candidate_test.exs` | R22 |
| SQ05-T16 | A value of each kind comes back from the engine; one that contains itself is left out; every one fits its type | `candidate_test.exs` | R23 |
| SQ05-T17 | A result that only looks small; a comparison that never ends while three other checks are running: they get their answers, and the old VM is gone | `peer_test.exs` | R24 |
| SQ05-T18 | A recursive classifier needs another starting state. Reject a bad transition, a missed alternative and a precondition. | `prefix_test.exs` | R25 |
| SQ05-T19 | Prove a three-state loop with two custom prefixes, compare with automatic search and try an inapplicable step first. | `tactic_test.exs` | R26 |

## Sources

- [R.01](../research/R.01-feasibility-on-real-code.md),
  [R.02](../research/R.02-prior-art-in-automatic-induction.md),
  [R.13](../research/R.13-induction-on-open-values.md),
  [R.15](../research/R.15-facts-found-by-running.md)
