---
sequent:
  id: "R.06"
  topic: "Why a new library"
  category: research
  status: complete
  created: "2026-12-25"
  updated: "2026-12-27"
  decision: adopted
  tags: ["rattle", "lynx", "maude", "scope", "name"]
---

# R.06 - Why a new library

## Summary

The original reason for Sequent was automatic proof search from compiled
Elixir, a `@spec` or a contract. [R.22](R.22-verification-for-elixir-agents.md)
revisits this choice with a direct comparison against Lynx 0.4.0 and Cedar.

## Question

Is a new library justified, and should it be built on Rattle?

## Method

Repositories, documentation, release history and public issue trackers, checked on 2026-12-25.
Rattle's prover and Lean were also run on small laws.

## Findings

### Rattle

[Rattle](https://github.com/anthropics/rattle) lets programmers state contracts
alongside the code they describe. Its proof assistant,
[AnTT](https://github.com/anthropics/rattle/blob/main/antt/docs/overview.md),
has a separate kernel that checks the proof terms its tactics produce.

AnTT was evaluated during prototyping. Sequent has no Rattle or AnTT dependency.
It reads Elixir's compiled clauses and sends questions to an SMT solver.
cvc5 supplies the proof and Ethos checks it. Sequent remains responsible for the
[translation and the induction steps](../specs/SQ.06-soundness-gates-and-trust.md#trusted-parts).

In the [engine comparison](R.04-engine-choice.md), AnTT handled the first
sample laws over natural numbers. It reached an internal limit on a law over
signed integers that Z3 and Lean finished.

### Lynx

[Lynx](https://github.com/josevalim/lynx) translates compiled Elixir to Lean and covers processes.
Three early attempts to automate our sample proofs failed. That observation
concerns those attempts alone. Lynx automates several kinds of GenServer
checks. In the [later comparison](R.22-verification-for-elixir-agents.md#one-refund-two-contracts)
we proved the same sequential law with both tools.

### Maude

[Maude](https://maude.cs.illinois.edu) uses equations and rewrite rules to model a
system. A reachability query can tell you whether two transitions can leave the
system in a forbidden state. With a depth limit, the answer covers only that depth.
Applying the result to an Elixir implementation requires a separate argument that
the code follows the model.

### Packages on Hex

[Theoria](https://hex.pm/packages/theoria) is a proof kernel in Elixir. Its documentation does not
describe proving existing functions. Bond, Norm and TypeCheck check contracts while the program
runs.

## Comparison

| Question | Approach | Evidence |
|----------|----------|----------|
| Does a function keep its contract? | Sequent | A proof under the stated model, a failing call or an explanation of what remains open |
| Can I write a proof about compiled Elixir in Lean? | Lynx | A proof checked by Lean |
| Can a sequence of transitions reach a bad state? | Maude search | A path to that state or the outcome of the search within its scope |
| Did this call meet its contract? | Runtime checks | The outcome of that call |

## The name

In logic, a *sequent* says: from these assumptions, this follows. The form goes back to Gerhard Gentzen,
1935. Each answer of the tool says the same thing, assumptions included, and claims no more.

Checked on 2026-12-26: the name is free on Hex. The same word is used by a Ruby framework for event
sourcing, and by small packages for other purposes on npm, PyPI and crates.io. "Entail" was
rejected because a Rust library for formal verification has that name.

## Decision

Adopted: a new library with no dependency on Rattle, Lynx or Maude. Look at Rattle again if it gets
an outside audit and steady maintenance.

[SQ.01](../specs/SQ.01-scope-and-verdicts.md) lists what is out of scope, and which tool to use
instead.
