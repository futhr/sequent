---
sequent:
  id: "SQ.13"
  title: "Same behaviour as before"
  domain: core
  status: draft
  priority: critical
  created: "2026-12-26"
  updated: "2026-12-26"
  tags: ["equivalence", "refactoring", "diff"]
  depends_on: ["SQ.03", "SQ.06", "R.10"]
---

# SQ.13 - Same behaviour as before

## Overview

`mix sequent --against main` compares the code with an earlier version and says, for each edited
function, whether it still behaves the same. Nobody writes a contract: the old version is the
contract. It is meant for clean-ups, speed work, and changes made by an assistant, where the
promise is "nothing changes".

## What "same" means

For every input, both versions return exactly the same value, or both do not return. They also
make the same calls to the outside world, with the same arguments and in the same order, as long as
the outside world gives the same answers.

Not compared: the kind and text of an error, the line in a log entry, time and memory. When a
function calls itself, the proof assumes that the inner calls agree. That is enough to show that
two versions never return different values. It is not enough to show that a loop which used to
end still ends. `same` therefore means "same, if both end".

## Answers

| Answer | Meaning |
|--------|---------|
| `same` | Proved, together with everything it leans on |
| `same_if` | Proved, if a named `@spec` or another named function holds |
| `different` | An input was found on which the two real versions differ |
| `open` | No answer. A person should look at this function |

`same_if` counts as `proved_if`, `different` as `refuted` and `open` as `unknown`
([SQ.01](SQ.01-scope-and-verdicts.md)).

## Requirements

### The earlier version

- **SQ13-R1** The new side is the working tree, compiled as usual. The old side is the last commit that
  `HEAD` and the named revision have in common, so that other people's later work on `main` is not
  reported. On `main` itself that shows the changes that are not committed yet. `--exact` takes the
  named revision itself.
- **SQ13-R2** The old side is written with `git archive` to `_build/sequent/against/<commit>`. The working
  tree, the index and Git's own records are not touched.
- **SQ13-R3** It is compiled there with the project's own dependencies, which are not compiled again. If
  `mix.lock` differs between the two versions, the answer is `aborted`, kind `deps_changed`. The
  message names the packages, and suggests the commit just after the change of `mix.lock` as the one
  to compare with. Nothing is downloaded.
- **SQ13-R4** If the old side does not compile, the answer is `aborted`, kind `compile`, with the first
  error.
- **SQ13-R5** The compiled old side is kept, by commit, Elixir version, OTP version and Mix environment.
  The five most recent are kept, and older ones are removed.
- **SQ13-R6** Compiling an earlier version runs its macros and its configuration. That is the same trust
  as `mix compile` on that commit, and the guide says so.
- **SQ13-R7** Old modules are read as data. They are never loaded into the VM that does the checking.

### What is compared

- **SQ13-R8** A function counts as edited when its own compiled text changed. Its callees are compared by
  name for this, so a change deep down does not list every caller.
- **SQ13-R9** Texts are compared exactly: `1` and `1.0` differ, and so do `x::binary` and `x::bitstring`.
  Positions, variable names, and the position inside a log call do not count.
- **SQ13-R10** Struct defaults and module attributes are part of the text of whatever uses them. A `@spec`
  is not: it is compared apart, and a change is listed as "the `@spec` changed".
- **SQ13-R11** Added and removed functions are listed. A public function that was removed is reported as
  `different`, with "no longer exists" in place of an input.

### How it is shown

- **SQ13-R12** A function with the same content on both sides is one function in the proof, also when it was
  moved or renamed.
- **SQ13-R13** While one edited function is checked, the others are assumed to behave the same. The
  assumption is recorded. The answer is `same` only if every function in that chain is proved
  without any other condition.
- **SQ13-R14** That assumption holds only between the old and the new version of one function, and only when
  that function was compared for every input.
- **SQ13-R15** When an edited function stops calling one helper and starts calling another, the tool tries to
  prove the two helpers equal.
- **SQ13-R16** Two anonymous functions that are written differently are equal if they behave the same for
  every argument.
- **SQ13-R17** If an answer leans on a `@spec`, the tool first tries to prove that `@spec` in both versions.
  If it cannot, the answer is `same_if` and names it.
- **SQ13-R18** Every input is tried first. If that fails, the inputs that both `@spec`s allow are tried. The
  answer says which of the two was shown.
- **SQ13-R19** Equalities between library functions, such as `map` then `join` and `map_join`, come from a
  fixed list. Each is tested against the real functions.

### Finding a difference

- **SQ13-R20** Both real versions run on the same random inputs. The old one runs in a second VM, started
  with OTP's `:peer`. Only pure functions are run, within the limits of
  [SQ.05](SQ.05-proof-search.md).
- **SQ13-R21** `different` is said only after both versions really gave different answers. An example from
  the engine alone gives `open`.

### Report

```text
$ mix sequent --against main
14 functions edited: 10 same, 1 same_if, 1 different, 2 open

different  Price.label/1                                      lib/price.ex:48
  Price.label(%{amount: 5, currency: nil}) returned "5 EUR" before, and "5 " now

open       Price.round_up/2                                   lib/price.ex:71
  300 inputs gave the same answer. The proof needs what Decimal.round/3 does.

same_if    Card.normalize/1                                   lib/card.ex:91
  if Digits.clean/1 returns what its @spec says
```

- **SQ13-R22** The order is `different`, `open`, `same_if`, and then a count of `same`.
- **SQ13-R23** The exit code is 0 only when every edited function is `same`. `--allow open` and
  `--allow same_if` relax it.

## Limits

- Dynamic calls, processes and other packages are the outside world. If a change reaches a function
  only through them, the edited function itself is still compared.
- Walking a value is assumed to have no effects. A stream over a file breaks this.
- A clause that was removed because no caller reaches it makes the function `open`. The tool does
  not look at callers.
- A new algorithm needs an induction that finds how the two loops relate. Expect `open`. Both are
  compared on short lists, and the message says up to which length they agree.

## Testing strategy

| Test | Verifies | Covers |
|------|----------|--------|
| SQ13-T1 | A branch that is behind `main`, with and without `--exact` | R1 |
| SQ13-T2 | `git status` and the list of worktrees are the same before and after, also after Ctrl-C | R2 |
| SQ13-T3 | A changed `mix.lock`, an old version that does not compile, and a machine without network | R3 R4 |
| SQ13-T4 | The second run compiles nothing; a sixth version removes the oldest | R5 |
| SQ13-T5 | The guide has the warning; no old module is loaded after a run | R6 R7 |
| SQ13-T6 | A commit without edits lists nothing; moving lines lists nothing; an edit deep down lists one function | R8 R9 |
| SQ13-T7 | A changed attribute, struct default and `@spec`; an added and a removed function | R10 R11 |
| SQ13-T8 | The 62 edits: no wrong `same`, every harmless one found | R9 R12 R15 R16 R19 |
| SQ13-T9 | A chain of assumptions with one false link gives no `same`, in any order | R13 R14 |
| SQ13-T10 | An edit that is harmless only if a `@spec` holds: with a provable one, an unproved one and a false one | R17 R18 |
| SQ13-T11 | The history set: `same` functions agree when both versions run | R13 R20 |
| SQ13-T12 | Each library equality on random input | R19 |
| SQ13-T13 | A wrong example from a fake engine gives `open` | R21 |
| SQ13-T14 | Order and exit code for a project with one of each answer | R22 R23 |

## Sources

- [R.10](../research/R.10-versions-and-rules.md),
  [R.11](../research/R.11-related-work-for-daily-use.md)
