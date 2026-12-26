---
sequent:
  id: "R.12"
  topic: "Separate program, or inside the VM"
  category: research
  status: complete
  created: "2026-12-26"
  updated: "2026-12-26"
  decision: adopted
  tags: ["ports", "nif", "cvc5", "lifecycle"]
---

# R.12 - Separate program, or inside the VM

## Summary

cvc5 can run as a separate program that Elixir talks to through a port, or inside the Erlang VM as
native code (a NIF). Both were built and measured on 140 real questions. Running inside the VM saves
about **half a millisecond** for each question. A single deeply nested formula then **kills the whole
VM**. Sequent uses separate programs, kept alive between questions, and has no native code.

## Question

Is it worth loading the engine into the VM to avoid the cost of a process?

## Method

cvc5 1.5.0 was linked into a small C++ NIF that ran on the VM's dirty CPU schedulers. The same version ran
as a command-line program in two ways: a new process for each question, and one long-lived process
that is reset between questions. The 140 questions are those of
[R.10](R.10-versions-and-rules.md), "does this edited function behave the same". Apple silicon with 18
cores, Elixir 1.20.4, OTP 29.

## Results

### Speed

Median time for one question:

| | New process | Long-lived process | Inside the VM |
|-|------------:|-------------------:|--------------:|
| One at a time | 9.7 ms | 3.1 ms | 2.6 ms |
| Four at a time | 7.4 ms | 2.8 ms | 2.9 ms |
| With a proof | 16.0 ms | not possible | 12.8 ms |

Starting cvc5 takes 4.2 ms, and starting an empty program 2.2 ms. Almost all of the gain comes from
keeping the process alive, and a port can do that. With four questions at a time the difference
is gone.

cvc5's safe mode, which writes complete proofs, does not work in a long-lived session. So a proof needs a
new process. That costs about 3 ms more than inside the VM, and it happens once for each closed
case.

### What happens when it goes wrong

| Test | Separate program | Inside the VM |
|------|------------------|---------------|
| A formula nested 200,000 deep | It answered, and the VM went on | The VM died, exit code 138 |
| A hard question with a limit of one second | Stopped after 1.00 s | Not measured |
| `kill -9` on the VM during a hard question, with a 2 s limit for each question | The engine was gone after 1 s | Not applicable |
| The same without a limit | The engine was still running after 4 s | Not applicable |

This is not a made-up danger. In [R.04](R.04-engine-choice.md), cvc5 crashed or hung on 2 of 33 laws and
on 2 functions. A crash of a separate program costs one answer. Inside the VM it costs the editor
session, the test run or the server that asked.

### What it would cost to ship

The NIF was 27 MB, and would have to be built and tested for each system, processor and NIF
version. The separate program is an official release of the cvc5 project, with a digest.

## Decision

Adopted: separate programs over ports, and a package of plain Elixir. The rules are in
[SQ.07](../specs/SQ.07-engines-and-confirmation.md):

- Long-lived sessions for the search, with a reset between questions and a token in every reply.
- A new process for each proof.
- A counted limit decides. A wall-clock limit on every question catches a stuck engine, and it also
  ends an engine whose VM was killed. No helper program is needed for that.
- A session is thrown away after any timeout, crash or strange reply.

Look at this again if the time spent on ports ever becomes a large part of a run. With 3 ms for a
question and 33 ms for checking its proof, it is not.
