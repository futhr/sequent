---
sequent:
  id: "SQ.05"
  title: "Proof search"
  domain: prover
  status: draft
  priority: critical
  created: "2026-12-25"
  updated: "2026-12-26"
  tags: ["induction", "budgets", "facts", "refutation"]
  depends_on: ["SQ.03", "SQ.04", "SQ.06", "R.01", "R.02", "R.13"]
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
        S->>E: once more, with a proof, for each closed case
    end
```

## Defaults

| Setting | First value |
|---------|-------------|
| Random inputs for each claim | 400 |
| Limit for one call of user code | 1,000,000 reductions, 64 MB |
| Engine budget, small then large | 200,000 then 2,000,000 counted steps |
| Length up to which open list claims are tried | 4 |

These values are part of every key ([SQ.08](SQ.08-incremental-checking-and-receipts.md)). They
are constants in one module. A change to them is a change to this table.

## Requirements

### Refuting

- **SQ05-R1** Real inputs come first. They are drawn from a seed made from the claim. The generator
  follows the `@spec`, `@requires`, `@example`, and the literals found in the code.
- **SQ05-R2** Each call runs in its own process with a memory limit and a reduction limit. The VM
  counts reductions, so a busy machine does not change the answer. Reductions are read while the call
  runs, and once more when it ends. A call that ends just over the limit is therefore treated like
  one that was stopped.
- **SQ05-R3** A call over a limit is counted as "did not return in time". It is not a failure, and it
  does not refute a claim.
- **SQ05-R4** Only pure functions are run ([SQ.03](SQ.03-program-meaning.md)).
- **SQ05-R5** A failing input is made smaller before it is shown. The smaller one fails too.
- **SQ05-R6** Inputs that fail `@requires` are not counted. The report gives the number that passed,
  and how many calls returned.
- **SQ05-R7** An example from the engine is a hint. It is run on the real code. If the run does not
  confirm it, the answer is `unknown`, kind `not_confirmed`.

### Closing cases

- **SQ05-R8** Budgets count engine steps. The ladder is the same for every claim: the small budget;
  the same with the possible shapes of each variable stated; then the large budget.
  The large budget is used until it was in vain once for a function. After three questions about a
  function that ran out of steps, the rest is not asked. The count starts at zero for each
  function, so an answer does not depend on what was asked before.
- **SQ05-R9** When the counted budget runs out, the case is open and the kind is `budget`. When the
  time guard fires, the answer is `aborted`, kind `guard`. The two are never mixed.
- **SQ05-R10** A recursive function is given to the engine as one equation for each clause shape. An
  equation is used only when the argument has that shape. The engine never unfolds a function on
  its own.
- **SQ05-R11** Functions that do not recurse are opened before the search starts.
- **SQ05-R12** A call is opened to the callee's body. Its contract is used instead only when the callee
  is `@trusted`, or when the contract is `proved` and the body alone was not enough. The verdict
  lists each contract that it used.

### Inductions

- **SQ05-R13** The list is fixed, in this order:
  1. no induction;
  2. the recursion of a function in the claim, when its arguments are distinct variables;
  3. the same after replacing compound arguments with variables, with and without the original
     conditions;
  4. the shape of each list.
- **SQ05-R14** A function offers its recursion only if it passed the termination gate. If it passed
  only for some inputs, it offers it only for those (SQ06-R3).
- **SQ05-R15** In each case, the smaller instances are assumed for all allowed values of the other
  variables. A smaller instance says all of the claim: that the calls return, and that the result
  is right.

### Facts

- **SQ05-R16** A fact is used only after it was proved in the same run, or was loaded under a matching
  key.
- **SQ05-R17** Facts come from a short list per library function, from a fixed list of common shapes
  such as `x + 0 = x` and associativity, and from `@spec` checks of callees that were proved. Each is
  run on concrete inputs before anyone tries to prove it.
- **SQ05-R18** A law can use another one when it names it: `uses: [a]`. The order in the file does not
  matter. A law never supports itself, directly or through others. Named laws are part of the key.

### Open claims

- **SQ05-R19** A claim about lists that stays open is tried for lists up to the default length. The
  answer is still `unknown`, with the remark "holds up to n elements".
- **SQ05-R20** The same claim gives the same verdict and the same strategy when functions or arguments
  are renamed or reordered.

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
[R.13](../research/R.13-induction-on-open-values.md) shows the same step on open values, for one
claim. How the whole set fares there is measured in M3.

## Known gaps, in order of value

| Gap | Example | Where |
|-----|---------|-------|
| Generalising accumulators and constants | A sum with a running total | M7 |
| The bytes of a binary | A frame is read back as it was written | M7 |
| Two unknown factors | Digits in any base | Later; hints from [SQ.10](SQ.10-model-assisted-hints.md) |

## Testing strategy

| Test | Verifies | Covers |
|------|----------|--------|
| SQ05-T1 | Same inputs from the same claim in two VMs; a literal in a guard is drawn | R1 |
| SQ05-T2 | Calls that loop, fill memory, and end just over the limit, on a quiet and on a busy machine | R2 R3 |
| SQ05-T3 | A function with an effect is never run | R4 |
| SQ05-T4 | A planted bug is shown with a small input; the counts in the report are right | R5 R6 |
| SQ05-T5 | An example that the real code does not confirm gives `unknown` | R7 |
| SQ05-T6 | A tiny budget gives `budget`; a fake engine that hangs gives `guard` | R8 R9 |
| SQ05-T7 | A function that calls itself with the same arguments does not hang the search | R10 R11 |
| SQ05-T8 | A verdict that used a contract lists it, and falls when the contract does | R12 |
| SQ05-T9 | One claim for each kind of induction, and one for each that must not be offered | R13 R14 |
| SQ05-T10 | A false law whose smaller instance does not return is not proved | R15 |
| SQ05-T11 | A false fact on the list is never used; two laws that name each other are refused | R16 R17 R18 |
| SQ05-T12 | A claim that fails first at length 5 is `unknown`, never `proved` | R19 |
| SQ05-T13 | The renamed and reordered copy of the claim set gives the same verdicts | R20 |

## Sources

- [R.01](../research/R.01-feasibility-on-real-code.md),
  [R.02](../research/R.02-prior-art-in-automatic-induction.md),
  [R.13](../research/R.13-induction-on-open-values.md)
