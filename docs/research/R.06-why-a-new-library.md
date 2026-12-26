---
sequent:
  id: "R.06"
  topic: "Why a new library"
  category: research
  status: complete
  created: "2026-12-25"
  updated: "2026-12-26"
  decision: adopted
  tags: ["rattle", "lynx", "maude", "scope", "name"]
---

# R.06 - Why a new library

## Summary

Elixir already has a way to prove programs by hand, Lynx. Designs can be explored with Maude. We found
nothing that gives an ordinary Elixir developer an automatic answer from the code itself, a `@spec`
or a contract. Sequent fills that gap and stays out of the others.

## Question

Is a new library justified, and should it be built on Rattle?

## Method

Repositories, documentation, release history and public issue trackers, checked on 2026-12-25.
Rattle's prover and Lean were also run on small laws.

## Findings

### Rattle

[Rattle](https://github.com/anthropics/rattle) is a language with a prover built in. It is serious
research. Named experts were impressed by it, though none vouched for its correctness.

It is not something to build on now. Nobody outside has audited it, by its own
[overview](https://github.com/anthropics/rattle/blob/main/antt/docs/overview.md). None of its 305 pull
requests had been merged at the time of checking, and proved programs need x86-64 Linux. Its
prover handled the first sample laws, which used natural numbers. On a law over signed integers it
stopped at an internal limit, where Z3 and Lean finished.

### Lynx

[Lynx](https://github.com/josevalim/lynx) translates compiled Elixir to Lean and covers processes. It is
the better choice when a person will write the proof. Three quick attempts to automate proofs on its
translation failed. That is weak evidence, but it supports a separate approach for automatic answers.

### Maude

[Maude](https://maude.cs.illinois.edu) explores the states of a design, up to a bound. The design is
written in Maude's own language. It does not prove a property of an Elixir function for every
input.

### Packages on Hex

[Theoria](https://hex.pm/packages/theoria) is a proof kernel in Elixir. Its documentation does not
describe proving existing functions. Bond, Norm and TypeCheck check contracts while the program
runs.

## Comparison

| Criterion | Sequent | Lynx | Maude | Runtime contracts |
|-----------|---------|------|-------|-------------------|
| Who finds the proof | tool | person | tool, up to a bound | no proof |
| Target | functions, best when pure | most Elixir | designs | any function |
| Holds for every input | yes | yes | within the bound | no |
| Failing input shown | yes | no | trace | when it happens |
| Install size | about 25 MB | about 3.7 GB here | tens of MB | none |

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
