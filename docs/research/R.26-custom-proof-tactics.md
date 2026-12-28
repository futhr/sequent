---
sequent:
  id: "R.26"
  topic: "What can a proof tactic change?"
  category: research
  status: complete
  created: "2026-12-28"
  updated: "2026-12-28"
  decision: adopted
  tags: ["elixir", "induction", "tactics", "extensions"]
---

# R.26 - What can a proof tactic change?

A switch starts dark. Each pulse toggles it. A marker leaves it alone.
We asked whether a loop that carries the current state agrees with
a recursive count of pulses modulo two. The first attempt returned
`unknown`. After the first pulse, the tail of the list starts with
the light on. A law about a dark start gives the induction step too
little information.

## Why a prefix helps

Let `P(t)` say both computations return and agree on `t`. Instead of
trying to establish `P` alone, establish both `P(t)` and `P([:pulse | t])`.
The latter addresses the missing starting state. For a finite alphabet
Sequent first tries each possible single symbol as a prefix.

For a three-position dial a single tick still misses the third position.
The [dial notebook](../../notebooks/custom-tactics.livemd) proposes two
prefixes, one tick and two ticks. The proposal does not mention a pause.
The checker still has to cover it.

1. Add the empty word to the proposed words `W`. Reject symbols outside
   the type. The empty word ensures that the conclusion includes `P(t)`.
2. Let `H(t)` be the conjunction of `P(w ++ t)` for all `w` in `W`.
   Check `H([])`.
3. For an arbitrary tail `t`, assume `H(t)` only for the step. Check
   `H([a | t])` for **each** allowed `a`. A prefix already in the
   hypothesis needs no second reading.

Structural induction on a proper list now gives `P` for all lengths.
Checking every list of length two would establish much less. The solver
checks the base and step together. The choice of constructors and the
encoding of the program remain part of Sequent's trusted code.

## What we measured

Run `mix test --seed 0 test/sequent/{prefix,tactic}_test.exs` in a checkout
with both engines installed. With sampling disabled, the switch passed
without a custom tactic. The dial remained open until the custom step.
An incorrect base, a reset on a pause and an exception after advancing
stayed unproved. The tests also check a failure after five cells and a
union with an unsupported alternative. The results agreed on Elixir
1.18.4 with OTP 27 and 1.20.4 with OTP 29.

The search admits up to four proposals per law. A prefix proposal uses
one to six words of one to four symbols over at most six literal atoms or
integers. A proposed induction on selected arguments uses the ordinary
decrease checks. Neither proposal can supply an equation or a proof result.
See [SQ.05](../specs/SQ.05-proof-search.md#custom-tactics) and
[SQ.06](../specs/SQ.06-soundness-gates-and-trust.md#trusted-parts).

## What a package can contribute

[Lynx 0.4.0](https://github.com/josevalim/lynx/blob/v0.4.0/lib/lynx/case.ex#L1697-L1772)
supports Lean imports before and after the translated modules. A package
can supply Lean tactics and theorems. [Lean tactics](https://lean-lang.org/doc/reference/latest/Tactic-Proofs/)
construct proof terms for a kernel to check. Use that route to develop a
new proof procedure or import mathematics. Sequent's smaller interface
lets an Elixir package choose and compose checked steps. It cannot add
a new logical rule or replace the checker.

A [Maude](https://maude.cs.illinois.edu/) specification can describe an
executable transition system. Connecting its rewrite rules to a live Elixir
implementation is a separate obligation. For questions about the probability of reaching a state,
[qMaude](https://maude.ucm.es/qmaude/) and [PVeStA](https://maude.cs.illinois.edu/tools/pvesta/)
address quantitative or statistical model checking. A count of observed
classification errors cannot answer such a question.

## A second source of lost information

Even a nonrecursive law can lose a relationship when a symbolic collection
becomes an arbitrary list. Compare `Map.new([n, n + 1], &{:key, &1})` with
`%{key: n + 1}`. The last duplicate wins for every integer. Retaining
both elements lets the checker establish this without a domain model.

The [Elixir Enum API](https://hexdocs.pm/elixir/1.18.4/Enum.html#sort_by/3)
and [Erlang term order](https://www.erlang.org/doc/system/expressions.html#term-comparisons)
determine the sorting cases. We checked the two installed Elixir sources
for short-circuiting, suffix selection, mapping and duplicate handling.
The evaluator considers either traversal order for a two-key plain map.
It handles at most four known list entries and sorts at most two. The
ordinary evaluator handles other shapes.

In `test/sequent/eval/collections_test.exs` seven positive laws passed
without sampling. Eleven false variants stayed unproved and all eleven
produced a failure on the BEAM with sampling. The separate pipeline
generator tried 600 claims from seeds 1 through 10. Of those, 181 had a
failing example and 161 were proved. No proof contradicted an observed
example. These counts cannot establish soundness on unseen programs.
