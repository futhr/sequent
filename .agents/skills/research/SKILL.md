---
name: research
description: Answer an open technical question with a source or a small experiment and record the decision in docs/research. Use for engine behaviour, Elixir and Erlang semantics, proof techniques, tool comparisons and design choices that change a spec.
---

# Answer a question

Input: one question, and what would change if the answer were different. If nothing would change, do not
start. Output: a note in [docs/research](../../../docs/research/README.md) and the change in the spec
that follows from it.

Prefer an experiment when it takes less than an hour. For the meaning of Elixir code, run it on the oldest
and the newest supported version. For the engine, use the pinned versions and the text that Sequent
really writes. Otherwise use primary sources: the reference manual, the paper, the source code at a
commit. Say so when you read only an abstract.

Try to break your own answer. Change the problem so that it should fail, and see whether it does. An
experiment that can only succeed shows nothing.

Write the note as the others are written: the answer first, then the question, the method, the results, the
limits, the decision. Mark each number as measured, read or inferred. Give the machine and the versions
for times. A negative result is worth a note, because it saves someone else the time.

Never send names, code or data of a private project to a search engine or another service. Do not
describe code from another repository of the maintainer.
