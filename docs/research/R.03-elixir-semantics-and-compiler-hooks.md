---
sequent:
  id: "R.03"
  topic: "Elixir semantics and compiler hooks"
  category: research
  status: complete
  created: "2026-12-25"
  updated: "2026-12-25"
  decision: adopted
  tags: ["semantics", "compiler", "typespecs"]
---

# R.03 - Elixir semantics and compiler hooks

## Summary

Contracts can ship at zero cost: placed in private functions that nobody calls,
they stay in debug information and add no bytecode. The compiled Elixir form
(`:elixir_v1`) is the only one that keeps them. `@spec` is a usable but dated
source of types, and `@after_verify` is not enough to decide what to recheck.

## Question

What must a reader of Elixir code know about the language, and which compiler hooks
are safe to build on?

## Method

About 100 snippets were compiled and run on Elixir 1.20.4 with OTP 29. The hook
experiments were repeated on seven Elixir versions from 1.17.3 to 1.22.0-dev.

## Findings

### Compiler

| Finding | Evidence |
|---------|----------|
| Contracts add no bytecode | `:beam_lib.md5` was equal with and without them on 1.17.3, 1.18.4, 1.19.6, 1.20.4, 1.20.5, 1.21.0-rc.0 and 1.22.0-dev |
| Only `:elixir_v1` keeps them | The Erlang and Core forms drop unreachable functions |
| All three forms change at a similar rate | 46, 48 and 45 of about 440 to 485 definitions changed from 1.17 to 1.22-dev |
| `@after_verify` misses callers of callers | In a chain A to D, editing D rechecked C and D only |
| Hashing the call closure works | Only affected contracts changed key in five edits |
| Typespecs will go | Elixir's documentation says they "will be phased out of the language" once signatures exist |
| Elixir does not check specs | A function returning a string under `:: integer` compiled with no warning |

### Behaviour that is easy to get wrong

| Topic | Fact |
|-------|------|
| Guards | A failure inside a guard means "no match", and `not` does not rescue it |
| Unused values | They still run, so they can still raise |
| `div`, `rem` | Truncate towards zero; most provers do not |
| Order across types | number < atom < tuple < map < list < binary, so `nil > 5` is true |
| Equality | `1 == 1.0` is true, `1 === 1.0` is false, and pattern matches are exact |
| Zero | `0.0 == -0.0` is true and `0.0 === -0.0` is false |
| Bytes | `<<256>>` is `<<0>>`, silently |
| Maps | Enumeration order is not specified |
| Map literals | Of a key written twice, the last one counts |
| Structs | A pattern checks only the name, never the field types |
| `with` | Without `else`, it returns the value that did not match |

### Contract libraries on Hex

Bond, Norm and TypeCheck each replace `@`, and two replacements in one module do
not compile. Nobody uses `@requires` or `@ensures` as attribute names.

## Comparative Analysis

| Criterion | `:elixir_v1` | Erlang form | Core |
|-----------|--------------|-------------|------|
| Keeps contracts | yes | no | no |
| Source names | yes | mangled | mangled |
| Documented | no, internal | yes | internal |
| Meaning of `with`, `for`, guards | ours to define | lowered | lowered |

## Decision

Adopted.

1. Read `:elixir_v1` behind one module, with a version check.
2. Test the translation against the VM for every function, every time.
3. Never assume a result type. Prove it.
4. Bring all types into one internal form, so that inferred signatures can replace `@spec`.
5. Decide what to recheck from a hash of the call closure.

These bind [SQ.02](../specs/SQ.02-contracts-and-capture.md),
[SQ.03](../specs/SQ.03-program-meaning.md) and
[SQ.08](../specs/SQ.08-incremental-checking-and-receipts.md).

## Sources

- [Type inference plans](https://elixir-lang.org/blog/2026/01/09/type-inference-of-all-and-next-15/)
- [Elixir 1.20 release](https://elixir-lang.org/blog/2026/06/03/elixir-v1-20-0-released/)
- [Erlang term order](https://www.erlang.org/doc/system/expressions.html)
- [Bond](https://hex.pm/packages/bond), [Norm](https://hex.pm/packages/norm), [TypeCheck](https://hex.pm/packages/type_check)
