---
name: implement
description: Change Sequent's library code - reader, evaluator, primitives, types, problems, engine sessions, certificates, induction, comparison of versions, reports or Mix tasks. Use for features and fixes. Not for text-only changes.
---

# Change the library

Input: the requirement numbers to satisfy. Output: the code, tests that name those numbers, and the
updated spec or task when they changed.

Read the owning spec, the module and its tests. The module map is in
[SQ.01](../../../docs/specs/SQ.01-scope-and-verdicts.md#module-map). If the spec does not say what should
happen, use [spec](../spec/SKILL.md) first.

Keep these lines clear:

- The evaluator produces values, conditions and sites. It never talks to the engine.
- `Sequent.Problem` is the only place that writes engine text. It gets generated symbols and integers.
- `Sequent.Engine` knows nothing about Elixir code. `Sequent.Report` knows nothing about the engine.
- State is passed as an argument, not kept in the process dictionary.
- Only `Sequent.Runner` calls user code, and only what `Sequent.Purity` allows.

For every new case in the evaluator, write down what the VM does for each kind of value: integer, float,
atom, binary, bitstring, empty list, proper and improper list, tuple, map, struct, function, process
id. If you are not sure about one of them, let it be unknown. An unknown costs a proof. A guess can cost
the project its point.

When you add a function to an allowed list, read its source for the installed version first. A name says
nothing about effects.

Work in this order: the trap or the failing test, the code, the true twin, the module docs. Then run the
test file, the soundness sets if [soundness-tests](../soundness-tests/SKILL.md) applies, and the checks
in [verify](../verify/SKILL.md).

Public functions have `@doc` and `@spec`. Comments say why, not what.
