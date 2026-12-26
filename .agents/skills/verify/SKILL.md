---
name: verify
description: Choose and run the checks for a change before a commit, a handoff, or any statement that something works, is fixed or is faster. Covers code, soundness sets, engine tests, documents and guidance, and says how to report results.
---

# Check before you say it works

Input: the final diff. Output: what ran, what it answered, and what did not run.

Look at `git status` and the diff first. Remove your own leftovers, and touch nothing else.

| Changed | Run |
|---------|-----|
| Any Elixir file | The test file for it, then `mix check` |
| Evaluator, primitives, purity, types, gates, facts, identity | Also `mix test --only soundness` |
| Engine, sessions, certificates | Also the tests with the fake engine, and those with the real one |
| `--against` | Also a run on a small Git repository made by the test, and `git status` afterwards |
| Capture of contracts | Also equal bytecode on the oldest and newest Elixir you have |
| Specs, research, tasks, README | The document check: links resolve, each requirement has one definition, runs in order and is covered by a test |
| AGENTS.md, skills | See [skill-editor](../skill-editor/SKILL.md) |

A skipped test is not a passed test. The engine tests skip when the programs are missing, so look for
that line. If something cannot run here, such as Linux on a Mac, say so.

After a fix, run the check that failed, and then the ones that the fix could have broken. Do not repeat a
long run that nothing has changed.

Report the three kinds of evidence apart: what you read, what you tested, and what the engine answered
with a checked proof. Give counts: "46 traps, 0 proved, 46 twins proved", not "soundness is fine".
