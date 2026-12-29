---
sequent:
  id: "SQ.13"
  title: "Same behaviour as before"
  domain: core
  status: implemented
  priority: critical
  created: "2026-12-26"
  updated: "2026-12-29"
  tags: ["equivalence", "refactoring", "diff"]
  depends_on: ["SQ.03", "SQ.06", "R.10", "R.14", "R.20"]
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

Not compared: the kind and text of an error or which value is thrown when both versions fail, line numbers in a log entry or in quoted code, time and memory. When a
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
- **SQ13-R2** The old side is written below `_build/sequent/against` through an index of its own. The working
  tree, the project's index and Git's records are not touched. `git archive` is not used, because it leaves out
  files that a project marks with `export-ignore`.
- **SQ13-R3** It is compiled there with the project's own dependencies, which are not compiled again. If
  `mix.lock` differs between the two versions, the answer is `aborted`, kind `deps_changed`. The
  message names the packages, and suggests the commit just after the change of `mix.lock` as the one
  to compare with. Nothing is downloaded. `--current-packages` compares anyway, with the packages of
  today on both sides. A package in the same repository that changed too gives `aborted`, kind `local_changed`.
- **SQ13-R4** If the old side does not compile, the answer is `aborted`, kind `compile`, with the first
  error.
- **SQ13-R5** Only the compiled modules of the old side are kept, by commit, Elixir version, OTP version and
  Mix environment. The five most recent stay, and older ones are removed. Paths of the folder in which they
  were compiled are changed to those of the project. Otherwise every macro that notes its file would look
  edited.
- **SQ13-R6** Compiling an earlier version runs its macros and its configuration. That is the same trust
  as `mix compile` on that commit, and the guide says so.
- **SQ13-R7** Old modules are read as data. They are never loaded into the VM that does the checking.

### What is compared

- **SQ13-R8** A function counts as edited when its own compiled text changed. Its callees are compared by
  name for this, so a change deep down does not list every caller.
- **SQ13-R9** Texts are compared exactly: `1` and `1.0` differ, and so do `x::binary` and `x::bitstring`.
  Positions and variable names do not count, and neither do the lines in a log call or in quoted code.
- **SQ13-R10** Struct defaults and module attributes are part of the text of whatever uses them. A `@spec`
  is not: it is compared apart, and a change is listed as "the `@spec` changed".
- **SQ13-R11** Added and removed functions are listed. A public function that was removed is reported as
  `different`, with "no longer exists" in place of an input. One that became private is "no longer public". A module that changed and has no readable
  Elixir code is `open`. A call into it is never taken to be the same in both versions.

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
- **SQ13-R19** A library function that is a short way to say something else, such as `Enum.sum_by/2` for a `map` and a sum, is
  read as its long form. The long forms are a fixed list. Each is tested against the real function.

### Finding a difference

- **SQ13-R20** Both real versions run on the same random inputs, one after the other, in one second VM that is started
  with OTP's `:peer`. Two VMs would not do: they can order the keys of a map differently. Only functions
  that can do no harm are run, within the limits of [SQ.05](SQ.05-proof-search.md): pure ones, and those that use
  nothing but the process dictionary besides.
- **SQ13-R21** `different` is said only after both versions really gave different answers. For a function that stays open,
  the engine is asked up to three times for input that tells the versions apart, and both are run with that. If they
  agree, it stays `open`. An example with two different values is preferred to one with an error, and for a
  private function the report says that perhaps nothing calls it like this.

### Report

```text
$ mix sequent --against main
14 functions edited: 10 same, 1 same_if, 1 different, 2 open

different  Price.label/1                                      lib/price.ex:48
  Price.label(%{amount: 5, currency: nil})
    before  returned "5 EUR"
    now     returned "5 "

open       Price.round_up/2                                   lib/price.ex:71
  Not a difference: 400 inputs gave the same answer in both versions.
  The proof may need to know more about:
    Decimal.round/3 at lib/price.ex:72

open       Price.publish/1                                    lib/price.ex:90
  It was not run, because it has effects, or calls something that may have them.
  The proof may need to know more about:
    Phoenix.PubSub.broadcast/3 at lib/price.ex:88 before the edit

same_if    Card.normalize/1                                   lib/card.ex:91
  if Digits.clean/1 keeps its @spec
```

- **SQ13-R22** The order is `different`, `open`, `same_if`, and then a count of `same`.
- **SQ13-R23** The exit code is 0 only when every edited function is `same`. `--allow open` and
  `--allow same_if` relax it.

### Private functions, and where the search ends

- **SQ13-R24** A private function that is not the same for every input is judged by its callers, with both versions of
  it read in place. If all of them behave as before, it is `same`, and the report says how many were judged this
  way. A caller that is private too is judged by its own callers. One without any caller is never
  judged like this.
- **SQ13-R25** A question is asked in several ways. The first assumes most. The second reads every edited function in place and assumes nothing
  about them. The others follow, and end with one that believes `@spec`s. After two that used up their steps, the function is `open`.

### Calls that do not name their target

- **SQ13-R26** An answer depends on every changed function that can be reached through a call that does not name it: `compare/2` of the
  module in `Enum.sort(list, Module)`, an implementation of a protocol, a function called by a module in a variable, the defaults of a
  struct in `struct(module, fields)`. This goes for calls inside the library too. When only the module is not known, each public function of that name
  counts, and inside a protocol only its implementations. A module that only one version has does not count, because it is no argument that both could be
  given. An implementation for a type that both have does. What a library or a package runs with `apply/3` belongs to the outside world.

### Loops and edited places

- **SQ13-R27** A function that stays open is compared place by place. Where both versions are built in the same way, the parts are compared
  instead of the whole. Two pieces that differ, that have no effects, and that give no name to something used outside of them, have
  to do the same for all values of their variables. Everything else has to be the same text and call the same functions.
- **SQ13-R28** If that is not enough and both versions are pure, they are compared by induction. No `@ensures`, and no `@spec` of a
  loop, is used in such a proof without being named in the answer.
- **SQ13-R29** What stays open after this is tried for short lists, as [SQ.05](SQ.05-proof-search.md) says. The answer is still `open`. A list
  for which the engine sees a difference is run in both versions, like every other example.
- **SQ13-R30** Functions, processes, references and regular expressions cannot be compared after a run: two of them are different even if they do the
  same. In a result they are left out, and everything around them is compared.
- **SQ13-R31** The same commit always gives the same code. A macro can go through a map, and the VM orders the atoms in a map of up to 32
  keys by when it first saw them. That depends on which file the compiler takes first, and on every name that stands before the map
  somewhere. So before an earlier version is compiled, all names in its sources become atoms, in alphabetical order. Then the clauses
  that a macro makes from such a map do not change because of an edit elsewhere. Three things are left. In a larger map, the order also
  depends on how many names there are, so an edit that adds one can change it. A name that a macro puts together while it runs is not
  known before. And the working tree is compiled by Mix as usual (SQ13-R1), where the order is left to chance. In these cases a
  function can be listed as edited although nobody edited it.

## Limits

- Other processes and the packages of others are the outside world. If a change reaches a function only through a message to a process, that
  function is `same`, and the edited one is reported.
- `value.name` without parentheses is read as a field. A module in `value` would make it a call. Elixir warns about that.
- Walking a value is assumed to have no effects. A stream over a file breaks this.
- A public function is judged for every input, also when nothing in the project calls it that way.
- A loop that collects its result in an argument is only compared for short lists when it was written in another way
  ([R.20](../research/R.20-loops-written-in-another-way.md)).
- In the refactoring commits of five public libraries, 23% of the edited functions were proved `same`
  ([R.14](../research/R.14-comparing-versions-on-public-history.md)).

## Testing strategy

| Test | Verifies | Where | Covers |
|------|----------|-------|--------|
| SQ13-T1 | A branch that is behind `main`, with and without `--exact` | `revision_test.exs` | R1 |
| SQ13-T2 | `git status`, the worktrees and the stash are the same before and after, also when the run is ended halfway | `revision_test.exs` `surroundings_test.exs` | R2 |
| SQ13-T3 | A changed `mix.lock`, and an old version that does not compile. No test takes away the network, since nothing asks for it | `revision_test.exs` | R3 R4 |
| SQ13-T4 | The second run compiles nothing; a sixth version removes the oldest | `revision_test.exs` | R5 |
| SQ13-T5 | The guide has the warning; no old module is loaded after a run | `guides_test.exs` `revision_test.exs` | R6 R7 |
| SQ13-T6 | A commit without edits lists nothing; moving lines lists nothing; an edit deep down lists one function | `against_test.exs` | R8 R9 |
| SQ13-T7 | A changed attribute, struct default and `@spec`; an added and a removed function | `against_test.exs` `against/conditions_test.exs` | R10 R11 |
| SQ13-T8 | The 76 edits: no wrong `same`, all 33 harmless ones found, the 2 that are out of reach say so | `against_test.exs` | R9 R12 R15 R16 R19 |
| SQ13-T9 | A chain of assumptions with one false link gives no `same`, in any order | `against/conditions_test.exs` | R13 R14 |
| SQ13-T10 | An edit that is harmless only if a `@spec` holds: with a provable one, an unproved one and a false one | `against/conditions_test.exs` | R17 R18 |
| SQ13-T11 | The history set: the 400 runs come first, and a function that differs in one is never `same` | `bench/history.exs` | R13 R20 |
| SQ13-T12 | Each long form next to the real function, on random and on strange input | `longhand_test.exs` | R19 |
| SQ13-T13 | A wrong example from a fake engine gives `open` | `against/conditions_test.exs` | R21 |
| SQ13-T14 | Order and exit code for a project with one of each answer | `command_test.exs` | R22 R23 |
| SQ13-T15 | A private function: the changed input is out of reach, in reach, reached through another private one, or the function is handed out as a value | `against_test.exs` | R24 |
| SQ13-T16 | A function with many hard questions ends after two of them; an unedited helper is read when needed | `against/conditions_test.exs` `against_test.exs` | R25 |
| SQ13-T17 | A changed `compare/2`, reached in seven ways; a changed, a new and an unchanged implementation of `String.Chars`; changed defaults of a struct; a log entry | `against/indirect_calls_test.exs` | R26 |
| SQ13-T18 | Nine harmless and eleven harmful edits of one place, most of them between effects | `against/edits_test.exs` | R27 |
| SQ13-T19 | 30 harmless rewrites of list code, 6 that collect something, 9 harmful ones, with and without runs | `against/loops_test.exs` | R28 R29 |
| SQ13-T20 | Random edits of random pipelines, compared without a run and then run | `generated_test.exs` `bench/generated.exs` | R19 R27 R28 R29 |
| SQ13-T21 | Results with an expression in them, that differ only there, and that differ elsewhere too | `new_things_test.exs` | R30 |
| SQ13-T22 | Clauses that are made from a map with atoms as keys, and an edit that names these atoms in the opposite order: only the edited function is listed | `revision_test.exs` | R31 |

## Sources

- [R.10](../research/R.10-versions-and-rules.md),
  [R.11](../research/R.11-related-work-for-daily-use.md), [R.20](../research/R.20-loops-written-in-another-way.md)
