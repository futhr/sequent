---
sequent:
  id: "SQ.14"
  title: "Rules as data"
  domain: core
  status: draft
  priority: high
  created: "2026-12-26"
  updated: "2026-12-26"
  tags: ["rules", "policies", "run-time", "after-0.1"]
  depends_on: ["SQ.03", "SQ.07", "R.10"]
---

# SQ.14 - Rules as data

## Overview

Many applications let people write rules: access policies, alert conditions, price tiers. The rules
are data, and exist only at run time. Sequent answers questions about a given set of rules by
reading the application's **own** interpreter, with the rules filled in and the request left open.
There is no second rule language, and no model that can drift from the code. This part follows
after 0.1.

## What a developer writes

```elixir
defmodule Access.Questions do
  use Sequent.Rules, run: &Access.decide/2, input: Access.Request.t()
end

Access.Questions.no_new_access(new_rules, old_rules, :allow)
# {:proved, info} | {:refuted, request} | {:unknown, reason}
```

`run` names a function that takes the rules and a request.

| Question | Meaning |
|----------|---------|
| `same(a, b)` | Both sets give the same answer to every request |
| `no_new_access(new, old, answer)` | Nothing gets `answer` that did not get it before |
| `never(rules, answer)` | No request gets `answer` |
| `can_match(rules, index)` | Some request is decided by this rule. If not, the rule is dead |
| `overlap(rules, index, index2)` | Two rules can match the same request |
| `check(rules, law)` | Any law over the interpreter |

`can_match` and `overlap` need to know which rule decided. They remove the rule and compare: a rule
is dead when the set without it gives the same answers.

## Requirements

- **SQ14-R1** The interpreter is ordinary Elixir and is not changed. It is pure, except for calls that are
  named as unknown.
- **SQ14-R2** What is known is computed. Recursion is followed only while it uses up known data, so
  reading always ends.
- **SQ14-R3** Reading has a counted budget. Over it, the answer is `unknown`.
- **SQ14-R4** `refuted` is returned only after the interpreter itself, run on the request, shows the problem.
  An example that does not hold up gives `unknown`.
- **SQ14-R5** `can_match` and `overlap` answer yes only with a request that was run.
- **SQ14-R6** Functions that the interpreter calls and that are not understood, such as a regular
  expression, are "same input, same answer". An answer that depends on more than that is
  `unknown`.
- **SQ14-R7** Same rules, same answer. The key contains the rules and the interpreter.
- **SQ14-R8** Every call has a deadline and returns by then. It is meant for a check before rules are saved,
  and for the person who edits them. The guide says never to call it during a live request.
- **SQ14-R9** Rules are untrusted input. Their size and depth are limited. They never become atoms, code,
  file names, command lines or engine text.
- **SQ14-R10** This part is a separate entry point with its own supervisor, started by the program that asks
  for it. The rest of Sequent stays a development tool.

## Once for all rules

If a claim should hold for *every* rule set, it is an ordinary law with the rules as an argument,
checked once in development:

```elixir
law accepted_rules_never_crash(rules :: term(), request :: Access.Request.t()),
  requires: match?({:ok, _}, Access.validate(rules)) do
  Access.decide(rules, request) in [:allow, :deny]
end
```

## Testing strategy

| Test | Verifies | Where | Covers |
|------|----------|-------|--------|
| SQ14-T1 | Each question with a known answer, on 5 to 200 rules, twice | not built, M6 | R1 R2 R7 |
| SQ14-T2 | Answers agree with a full search on small sets | not built, M6 | R4 R5 |
| SQ14-T3 | An engine that invents a request never causes `refuted` or a yes | not built, M6 | R4 R5 |
| SQ14-T4 | An interpreter with a regular expression: a question that depends on it, and one that does not | not built, M6 | R6 |
| SQ14-T5 | Hostile rules: deep nesting, huge lists, odd strings, engine syntax. No new atoms afterwards | not built, M6 | R3 R8 R9 |
| SQ14-T6 | An application that does not ask for it starts no process | not built, M6 | R10 |

## Sources

- [R.10](../research/R.10-versions-and-rules.md),
  [R.11](../research/R.11-related-work-for-daily-use.md)
