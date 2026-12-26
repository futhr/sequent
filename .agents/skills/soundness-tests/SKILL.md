---
name: soundness-tests
description: Write or run the tests that try to make Sequent prove something false. Use whenever the evaluator, a primitive, purity, a type, a gate, a fact, an induction, function identity or certificate checking changes, and first of all when a wrong proved or same was found.
---

# Try to make it prove something false

Input: the mechanism that changed. Output: traps that fail without the change's safeguard, true twins
that still pass, and the results.

Work without random inputs. They refute most false laws before the prover sees them, and so hide its
mistakes.

A **trap** is a false law with an input that shows it. Run that input on the VM first. A trap that is
really true teaches the wrong thing. Its **twin** is the closest true law. Without the twin, a prover that
answers `unknown` to everything passes.

Choose traps from the mechanism:

- **Values and patterns:** the same law for every kind of value. `1` and `1.0`, `0.0` and `-0.0`,
  `nil` and `false`, improper lists, `<<1::3>>`, structs where a map is expected, pins, names used twice.
- **Not returning:** a value that nobody uses, an argument on one branch, a guard that raises, a callee's
  callee, a function that loops only for some inputs.
- **Purity:** an effect in every position. In a guard helper, in a function passed to `Enum`, behind `&f/1`,
  in a struct default, in a cycle of two functions asked in both orders.
- **Types:** a function that breaks its `@spec` in the last list element, in the second clause, at the end of
  a range, behind an alias in another module.
- **Two versions:** a changed literal, another binary type, two effects swapped, one effect done twice, a
  changed attribute, a chain of helpers with one false link.
- **Certificates:** a proof of another problem, a removed assertion, an extra command, an engine that lies.

Then ask what the change makes *equal* or *known*. Most false proofs came from treating two things as
the same, or an unknown as a value. The list of old causes is in
[R.07](../../../docs/research/R.07-attack-on-the-prototype.md) and
[R.09](../../../docs/research/R.09-open-world-reading.md).

Finally run the generator with new seeds:

```console
$ MIX_ENV=test mix run bench/generated.exs --minutes 5
```

It ends with an error if a false claim was proved, or if the evaluator and the VM disagree, and prints the code. Report how many claims
were proved, because only a proved one can show a hole. When you teach the evaluator a new form, teach the generator the same form.

If you find a wrong answer, follow "When Sequent is wrong" in
[CONTRIBUTING.md](../../../CONTRIBUTING.md): reduce it, add the trap, see it fail, fix the cause, and look
for the same cause elsewhere.
