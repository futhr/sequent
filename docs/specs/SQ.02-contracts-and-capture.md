---
sequent:
  id: "SQ.02"
  title: "Contracts and capture"
  domain: language
  status: implemented
  priority: critical
  created: "2026-12-25"
  updated: "2026-12-28"
  tags: ["contracts", "macros", "zero-cost", "reader"]
  depends_on: ["SQ.01", "R.03", "R.13"]
---

# SQ.02 - Contracts and capture

## Overview

This spec defines what a developer writes, how it reaches the prover without changing the
compiled program, and how compiled modules are read. Reading is part of M1, and contracts are part of M3.

## What a developer writes

```elixir
defmodule Knapsack do
  use Sequent

  @requires limit >= 0
  @ensures Enum.sum(result) <= limit
  @spec pick([pos_integer()], integer()) :: [pos_integer()]
  def pick(sizes, limit)
  def pick([], _), do: []
  def pick([size | rest], limit) when size <= limit, do: [size | pick(rest, limit - size)]
  def pick([_ | rest], limit), do: pick(rest, limit)

  law picking_twice_changes_nothing(sizes :: [pos_integer()], limit :: non_neg_integer()) do
    pick(pick(sizes, limit), limit) == pick(sizes, limit)
  end
end
```

If the second clause forgets to lower the limit, the answer is `refuted` with
`pick([4, 2], 4)`.

| Form | Use |
|------|-----|
| `@requires expr` | What callers must provide. Uses argument names |
| `@ensures expr` | What the function promises. Also has `result` |
| `law name(x :: type), requires: expr do ... end` | A claim over several functions |
| `law name(x :: type), uses: [:other] do ... end` | The same, with the help of other laws of the module |
| `defghost name(args), do: expr` | A helper used only in contracts and laws |
| `@trusted "reason"` | Skip the proof. Everything that relies on it becomes `proved_if`. Random runs still happen |
| `@raises ArgumentError` | This function may raise that on purpose. "Never raises" then covers only other failures |
| `@example pick([3], 5)` | An allowed input, for a `@requires` that hardly any other one passes |

One name exists only inside contracts and laws. `implies(a, b)` is "if `a`, then `b`", and does not
look at `b` when `a` is false.

An operator such as `a ~> b` would be shorter. Elixir reads it before `==`, `and` and `>`, though,
so `x > 0 and y > 0 ~> z == 0` would mean something else without any warning. A claim that says
something else than its author meant is the worst mistake a prover can help with.

A module with `use Sequent` also gets two checks for each public function with a `@spec`: it
never raises, and it keeps its `@spec`. `use Sequent, check: :contracts` turns these off. The only other option is `at: false`, see SQ02-R11.

### Without a dependency in `lib/`

A Hex library can be checked without depending on Sequent in what it ships. Its laws then stand in a module that is compiled only for tests:

```elixir
# test/support/knapsack_laws.ex
defmodule KnapsackLaws do
  use Sequent

  law fits(sizes :: [pos_integer()], limit :: non_neg_integer()) do
    Enum.sum(Knapsack.pick(sizes, limit)) <= limit
  end
end
```

Such a law says what `@requires` and `@ensures` would say, but only about public functions, and no other proof leans on it. The first draft of this
spec had a form of its own for this, `contract pick(sizes, limit), requires: ..., ensures: ...` in a module that names the other one. It is gone. It would
have been a second way to write each contract, and a reader of `Knapsack` could not have seen that it has any.

### Later

Two forms come with M7. Until then the compiler does not know them.

| Form | Use |
|------|-----|
| `@covers "PAY-6"` | The requirement that the next claim comes from. Shown in messages and receipts, so it comes with these |
| `failed?(call)` in `@ensures` | True when that call answered `{:error, _}` during the run |

`failed?` would let a function promise that it never turns an error into an empty answer:

```elixir
@ensures implies(failed?(Store.load(id)), match?({:error, _}, result))
```

`mix sequent --sweep --lost-errors` already looks for this mistake in functions without a contract (SQ.09), and that is why the form can wait.

## Requirements

### Reading

- **SQ02-R1** The reader accepts only `:elixir_v1` debug information in a version that it knows.
  Any other module that was written in Elixir gives `unknown`, kind `unsupported`, and the report names the compiler option
  that is missing. A contract in such a module would go unnoticed otherwise, so this counts for the exit code also when no other
  module has one.
- **SQ02-R2** Where the source is not what runs, it is not read. A function that a native library can
  replace has only a stand-in in the source. Such a function is an unknown part, counts as impure, and
  is never run. `@nifs` says which functions these are. A module that names `load_nif` or `nif_error`
  and has no such list loses all of its functions, but keeps its contracts. The same goes for a module
  with a `parse_transform`, which is applied after the debug information was written. What other
  libraries wrap around a function is ordinary code by then, and is read.
- **SQ02-R3** Reading a BEAM file never loads the module and never creates atoms from anything but
  that file.
- **SQ02-R4** Each function, private or public, can be asked about alone. One function with effects
  never makes the rest of its module unreadable.

### Capturing

- **SQ02-R5** Contracts, laws and ghosts add no bytecode. `:beam_lib.md5/1` is equal with and
  without them, in every environment.
- **SQ02-R6** Each contract becomes one private function that nothing calls. Its name carries the
  kind, the function, its arity and an index. A line number is never part of an identity. Its first line holds the expression as it was written, for
  messages. The argument types of a law are kept as a hidden type of the same name, because the compiler drops the `@spec` of a function that nothing
  calls.
- **SQ02-R7** A mistake in a contract is a compile error at the contract's own line. Where Elixir itself finds it, there is a column too.
- **SQ02-R8** Argument names come from the function head, or from the clauses when they all agree
  after dropping a leading underscore. If the contract mentions an argument that has no single name, the compile error asks
  for a head. One that it does not mention needs no name.
- **SQ02-R9** A parameter named `result` is an error on a function with `@ensures`.
- **SQ02-R10** A function with a contract has a `@spec`, and every law argument has a type.
  Otherwise the module does not compile.
- **SQ02-R11** `use Sequent, at: false` offers `requires/1` and `ensures/1` for modules where
  another library already replaces `@`.
- **SQ02-R12** A law inside a module may call its private functions. A law in another module may
  call public ones only.
- **SQ02-R13** `implies/2` is not available outside contracts and laws.
- **SQ02-R14** The dependency is used with `runtime: false`. A compiled module never refers to
  Sequent.

### Running

- **SQ02-R15** Contracts and private functions run in a **twin module**. It is built in memory
  from the same debug information, under another name, with every function public. A failing
  input for a public function is run again on the original before it is reported.
- **SQ02-R16** A contract holds only if it returns exactly `true`. If it raises, does not return, or
  gives any other value, it does not hold. A caller must prove that `@requires` returns
  `true`.
- **SQ02-R17** A contract may call pure functions only. If it can reach an effect, the claim is
  `unknown`, kind `unsupported`, and names the effect.

### Models and assumptions

- **SQ02-R18** A model of a function that is not understood is an ordinary Elixir function. The entry
  `{&Real.fun/2, &Model.fun/2}` under `models:` in `.sequent.exs` names it, and a proof then reads the model wherever the function
  is called. Every claim that uses it is at best `proved_if`, also when it does so only through a `@spec` or through a function
  that has to return. Inside of the model, the real function is the real one.
- **SQ02-R19** Before anything is proved, each function and its model run on the same random arguments. After one difference the
  exit code is 1, and every answer that leans on the model is `unknown`, kind `refuted_assumption`. A model never makes it
  allowed to run something: only what is pure without any model is run. If one of the two is not, the report says that they were
  not compared.

A model belongs to the project and not to a module, so it stands in `.sequent.exs`. It then works for `--sweep` without
`use Sequent`, and needs nothing at compile time. An earlier version of this text had a second file, `.sequent.assumptions`, with
everything that is taken on trust. It is gone. There are two places for that now, `@trusted` with its reason above a function and
`.sequent.exs`, both are written by hand, and a review sees each change of them. A generated copy adds nothing but a way to be out
of date.

While two versions are compared there are no models. A call of the same function with the same arguments is equal in both anyway.

### Functions as arguments

- **SQ02-R20** An argument of a law that is a function stands for every pure function that returns
  for all arguments of its type. `f.(x) == f.(x)` is therefore true, although a function with
  effects could break it.
- **SQ02-R21** A function can have several `@requires` and `@ensures`. All `@requires` have to hold. Each `@ensures` is a claim with an
  answer of its own. Others may lean on what a function ensures only when all of its `@ensures` are proved.
- **SQ02-R22** `@raises` takes an exception or a list of them, and any other value is a compile error. A
  place in the code counts as meant only when it is known exactly which exception is raised there:
  `raise` with an exception that the code names, and what the VM raises when no clause fits, a key is
  missing or a calculation fails. A `throw`, an `exit`, and a call that is not understood never count.
- **SQ02-R23** An `@example` is a call of the function below it. Its arguments are an input that is tried
  before the random ones, also when no generator exists for a type. The numbers and names in it are used
  for other inputs. It has to fit the `@spec` and to pass every `@requires`. If it does not, the claims
  about the function are `unknown`, kind `wrong_example`, and the answer names the line.
- **SQ02-R24** `defghost` writes a private function that only contracts and laws use. Like them it leaves nothing in the bytecode.

### Custom tactics

- **SQ02-R25** A law may name up to four tactic modules with `tactics:`.
  At compilation each module's `plan/1` receives the law name and ordered
  argument names. The compiler records the module and its proposed steps
  as contract data. A plan may decline with `[]`. Reject malformed or
  oversized plans at compilation. Reading a law never loads or calls a
  tactic. A changed plan changes the reviewed digest. With no tactics the
  declarations and runtime bytecode stay unchanged.

## Evidence

A module was compiled with and without contracts, laws and ghosts. The stripped BEAM file had
642 bytes both times, and the same MD5. [R.03](../research/R.03-elixir-semantics-and-compiler-hooks.md)
repeated this on seven Elixir versions. Building the twin took 6 ms.

The compiler drops private functions that nobody calls, and keeps them in the debug
information. That is how contracts cost nothing. It also means that the original module cannot
run them, which is why the twin exists. Staying quiet about unused private functions relies on
internal compiler behaviour, so SQ02-R5 is tested on every supported version.

## Error handling

| Mistake | Response |
|---------|----------|
| Unknown name in a contract | Elixir's own compile error |
| `@requires` with no function after it | Compile error naming the attribute |
| No `@spec` on a function with a contract | Compile error at the function |
| Debug information missing | `unsupported`, with the compiler option to set |

## Testing strategy

| Test | Verifies | Where | Covers |
|------|----------|-------|--------|
| SQ02-T1 | BEAM files with no debug information, with Erlang code, and with a future version number | `reader_test.exs` | R1 |
| SQ02-T2 | Modules with a native library, with and without `@nifs`, one with a parse transform, and one that has only the name `load_nif`: no replaced function has code, or is run | `native_test.exs` | R2 |
| SQ02-T3 | Reading a module that is not loaded leaves it unloaded | `revision_test.exs` | R3 |
| SQ02-T4 | A pure function next to a GenServer callback is answered | `written_test.exs` | R4 |
| SQ02-T5 | Equal bytecode for a sample module on every supported Elixir version | `contract_test.exs` | R5 R14 R24 |
| SQ02-T6 | Moving a contract down ten lines changes no identity; a valid one gives no compiler warning | `contract_test.exs` `written_test.exs` | R6 |
| SQ02-T7 | Position and text of the error for each mistake above | `contract_test.exs` | R7 R8 R9 R10 R13 |
| SQ02-T8 | Compiling next to a library that replaces `@` | `written_test.exs` | R11 |
| SQ02-T9 | A law in the module and one outside it, calling a private function | `written_test.exs` | R12 |
| SQ02-T10 | The twin and the original agree about every public function of eight modules, for random arguments | `twin_test.exs` | R15 |
| SQ02-T11 | A contract that raises, loops or returns `4` does not hold | `written_test.exs` | R16 |
| SQ02-T12 | A contract that reads the clock is named as unsupported | `written_test.exs` | R17 |
| SQ02-T13 | A right model gives `proved_if`, for a loop, a law and an `@ensures` too. One that hands everything to an impure function gives nothing | `modelled_test.exs` | R18 |
| SQ02-T14 | A wrong model is found and takes back what leans on it, also after an edit of the model alone. A function with an effect is not run | `modelled_test.exs` `command_test.exs` | R19 |
| SQ02-T15 | Laws about any function: the same twice, its declared result, an input that it does not take | `function_types_test.exs` | R20 |
| SQ02-T16 | Of two `@ensures`, one is wrong, first or last: each gets its own answer, and nothing leans on the function | `promises_test.exs` | R21 |
| SQ02-T17 | Functions that raise what they say, and others that raise something else: earlier, in place of it, in the library, or by `throw`. The table of exceptions is compared with the VM | `errors_test.exs` | R22 |
| SQ02-T18 | Conditions that random inputs do not pass, with an example and without; examples of the wrong type, outside the condition, that raise, and that have an effect | `examples_written_test.exs` | R23 |
| SQ02-T19 | Read a plan after removing the tactic module. Reject invalid steps, check the digest and compare runtime code. | `tactic_test.exs` | R25 |

## Not planned

Reading the contracts of other libraries as input. Their expressions may have effects, and each
has its own rules for old values and exceptions.

## Sources

- [R.03](../research/R.03-elixir-semantics-and-compiler-hooks.md),
  [R.07](../research/R.07-attack-on-the-prototype.md)
