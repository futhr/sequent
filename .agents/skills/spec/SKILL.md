---
name: spec
description: Define or change what Sequent must do, in docs/specs, before code is written. Use for new behaviour, a changed verdict, default, limit, output or exit code, and when an experiment shows that a requirement is wrong. Not for wording fixes.
---

# Change a spec

Input: the behaviour to define, the evidence for it, and the spec that owns it. Output: requirements that
someone can implement and test without asking.

Find the owner in the [spec index](../../../docs/specs/README.md). One behaviour has one owner. Other
specs link to it.

Write each requirement so that a test can fail it. Say what happens for good input, for bad input, when
the budget runs out, when the engine is missing, and when the code is not understood. Give every limit
a first value. If you cannot decide something, run a small experiment or pick the choice that can
only cost a proof. Do not leave a question in the text.

Ask of every new rule: can it make a false claim provable? If yes, it needs a gate in
[SQ.06](../../../docs/specs/SQ.06-soundness-gates-and-trust.md) or an entry in the list of trusted
parts, and a trap in the test table.

Give a new requirement the next free number. Never use a number again. Add it to the "Covers" column of
at least one test. Then look for places that say the opposite: `rg` the old words in `docs/` and in
the module docs.

Update the status only when the named tests exist and pass. Update the
[task list](../../../docs/tasks/sequent-tasks.md) when the work changes. Finish with the document check of
[verify](../verify/SKILL.md).
