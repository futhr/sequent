---
name: write-docs
description: Write or edit text that people read - README, guides, specs, research notes, module docs, error messages, changelog and commit subjects. Use for every substantial text change and for a last pass over text written with code.
---

# Write for the reader

Input: the text, who reads it, and the facts behind it. Output: text that says what is true, in as few
plain words as that takes.

Start with what the reader needs first. In a guide that is what to do. In a note it is the answer. In an
error message it is whether the code is wrong or the tool is stuck.

Write as one person explaining something to another. Use short sentences, the usual words, and the same word
for the same thing every time. The words of this project are defined in
[SQ.01](../../../docs/specs/SQ.01-scope-and-verdicts.md#words-used-in-the-specs). Name who does what:
"Ethos checks the proof", not "the proof is validated". Give an example before a rule when the rule is
hard.

Take out what carries nothing: introductions, summaries of what was just said, praise, "simply", "robust",
"seamless", "comprehensive", "powerful", sentences of the form "not only X but also Y", groups of three for
the rhythm, bold words at the start of every list item, and dashes where a full stop does the job. A list
is for things of the same kind. Two sentences are better than a list of two.

Keep claims to what was shown.

- `proved`, `proved_if_returns` and `unknown` are never mixed. A test run is evidence, not a proof.
- A number comes with its set and with what it was measured on.
- What is planned is written as planned. The [task list](../../../docs/tasks/sequent-tasks.md) says what
  exists.
- Limits stand next to the promise, not at the end.

For module docs: the first line says what the module is for. Examples are doctests when they can run
without the engine. Do not explain what the code already says.

Read it once more as someone who has never seen the project. Then check the links and run the examples.
