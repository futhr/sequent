---
sequent:
  id: "R.22"
  topic: "Verification for Elixir agents"
  category: research
  status: complete
  created: "2026-12-27"
  updated: "2026-12-27"
  decision: adopted
  tags: ["elixir", "lynx", "rattle", "ports", "agents", "jev"]
---

# R.22 - Verification for Elixir agents

An agent can prove that a shop never pays an ineligible customer by refusing
every refund. Sequent and Lynx both accepted that implementation under the
one-way rule. Both caught the omission once we required the shop to pay
eligible customers who had approval. **Who controls the requirement matters
as much as who checks the proof.**

Keep Sequent for automatic checks of pure Elixir. Use Lynx when the proof
needs a stronger theorem or has to account for processes. Model retries
separately. Keep model predictions outside the proof. These choices narrow
the claim in [R.06](R.06-why-a-new-library.md) about what other tools can do.

| Question | Where to start | What remains to check |
|---|---|---|
| Does the patch grant exactly the requested exception? | [One policy in Sequent, Lynx and Cedar](#a-policy-change-an-agent-can-review) | Who controls the reference and the exception? |
| Can an agent's patch violate a contract? | [Sequent and Lynx on the same law](#one-refund-two-contracts) | Is the contract complete? Do callers meet its assumptions? |
| Can a retry pay twice? | [TLC experiment](#two-attempts-at-one-payment), Lynx or Maude | Do the model and the real payment service agree? |
| Would a different prover help? | [Solver comparison](#one-encoding-two-solvers) and [native tools](#what-to-run-outside-the-beam) | Who justifies the translation from Elixir? |
| How can a coding agent use the result? | [Review policy](#a-review-policy-for-coding-agents) | Which claims and assumptions did the reviewer approve? |
| Can Jev help? | [Decision models](#where-jev-fits) | How accurate is the model on the traffic it sees? |

## Method and scope

On 27 December 2026 we looked for tools that accept existing Elixir or Erlang,
tools that check a separate model, and engines a BEAM application could call.
We checked package documentation, upstream manuals and selected papers. The
tables of alternatives describe what we **read**. The experiments report
what we **ran**. The recommendations are our judgement. This search covers
overlapping capabilities and may have missed other packages.

We ran the experiments on Apple silicon, macOS 27.2.1, Elixir 1.20.4 and
OTP 29.0.4. We used Sequent 0.1.0-dev at `4643bb3` for the refund and
solver runs, then tested the reviewed claims feature in `4d65143`.
Both used cvc5 1.5.0 and Ethos 0.3.0. We sent nothing to a model.
We measured neither model quality nor relative speed.

## One refund, two contracts

The shop owns the eligibility check. An adviser supplies a recommendation.
The adapter has already converted a missing or malformed reply to
`:unavailable`. That leaves eight possible calls. An exhaustive table test
would also settle this example. Its small size lets us inspect what each
verifier did.

```elixir
defmodule Refund do
  use Sequent

  @ensures result != :pay or (eligible and decision == :approve)
  @spec decide(boolean(), :approve | :review | :deny | :unavailable) :: :pay | :hold
  def decide(eligible, decision)
  def decide(true, :approve), do: :pay
  def decide(_, _), do: :hold
end
```

The first rule says when the shop **may** pay. For the second, replace the
postcondition with `@ensures (result == :pay) == (eligible and decision == :approve)`.
It also says when the shop **must** pay. Try both in the
[refund Livebook](../../notebooks/agent-decisions.livemd).

### Measured results

| Implementation | Rule | Sequent | Lynx with Lean |
|---|---|---|---|
| As written | May | `proved` | Proof accepted |
| As written | May and must | `proved` | Proof accepted |
| Replace `true` with `_` in the paying clause | May | `refuted` | Proof stopped on `false, :approve` |
| Same edit | May and must | `refuted` | Proof stopped on `false, :approve` |
| Delete the paying clause | May | `proved` | Proof accepted |
| Same deletion | May and must | `refuted` | Proof stopped on `true, :approve` |

Sequent replayed `Refund.decide(false, :approve)` returning `:pay` and
`Refund.decide(true, :approve)` returning `:hold` on the VM. A failed Lean
tactic alone would leave a proof open. Here the remaining goals named the
same arguments as the failing calls.

All six versions passed Sequent's automatic return type and exception checks.
[Dialyzer](https://www.erlang.org/doc/apps/dialyzer/dialyzer.html) 6.0.2
also issued no warnings on the six compiled `Refund` modules, using the
development PLT with `-Werror_handling`. Both return atoms are legal.
The policy lives in the relationship between the arguments and the result.
The Elixir compiler did warn about some constant comparisons when we wrote
the corresponding expressions inside the Lynx test.

### Repeating the Sequent run

In a fresh Mix project with Sequent as a path dependency, save the module
in `lib/refund.ex`. Compile each version before collecting its output.

```console
$ mix compile --warnings-as-errors
$ mix sequent --format json --fresh --jobs 1 --all > one.jsonl
$ mix sequent --format json --fresh --jobs 4 --all > four.jsonl
$ cmp one.jsonl four.jsonl
```

We ran each check twice in separate processes. Across 24 checks, the four
files for each version were byte-identical. The exit code was 1 for a
refutation and 0 otherwise. Each claim reported 400 trials that returned.
Repeating trials over eight inputs adds no evidence of universality.

We repeated each version once with one worker on Elixir 1.18.4/OTP 27.3.4.18
and 1.20.5/OTP 29.1.2. The verdicts and counterexamples agreed. The run
records include versions, so we compared fields across installations. One
function gives little evidence about scheduling in a large project.

### Repeating the Lean run

In a second Mix project use `{:lynx, "== 0.4.0", only: :test}` and
Lean 4.36.0. Put the following in `test/refund_test.exs` and run
`mix test test/refund_test.exs --seed 0`. Change the same clause as above.
For the one-way rule, replace the left side and outer equality with
`decide(eligible, decision) != :pay or`. Keep the proof fixed.

```elixir
defmodule RefundTest do
  use ExUnit.Case
  use Lynx.Case

  def decide(true, :approve), do: :pay
  def decide(_, _), do: :hold

  laws "payment policy" do
    law decisions(eligible, decision),
      requires: eligible in [true, false] and decision in [:approve, :review, :deny, :unavailable],
      ensures: (decide(eligible, decision) == :pay) == (eligible and decision == :approve),
      proof: ~LEAN"""
      simp [«decisions:requires/2»] at requires
      have inputs : (eligible = .atom "true" ∨ eligible = .atom "false") ∧
          (decision = .atom "approve" ∨ decision = .atom "review" ∨
           decision = .atom "deny" ∨ decision = .atom "unavailable") := by grind
      rcases inputs with ⟨rfl | rfl, rfl | rfl | rfl | rfl⟩ <;> rfl
      """
  end
end
```

The proof turns the precondition into two finite choices and checks each
combination by reduction. We supplied that argument in Lean. Sequent found
its own argument from the contract. Lean checked the translated law in its
kernel. Ethos checks the solver obligations that Sequent relies on. Neither
checker establishes that its translator got Elixir right.

## Two attempts at one payment

Assume a correct decision of `:pay`. The first request succeeds, its reply
is lost and a worker sends the same request again. No change to the pure
function can tell us whether two transfers occur.

We wrote this TLA+ model in `Refunds.tla`. Both attempts refer to the same
order. A step represents a completed request. The last state repeats.

```text
---- MODULE Refunds ----
EXTENDS Naturals
CONSTANT deduplicate
VARIABLES paid, attempts
Init == /\ paid = 0
        /\ attempts = 0
Next == IF attempts < 2
        THEN /\ attempts' = attempts + 1
             /\ paid' = IF deduplicate /\ paid > 0 THEN paid ELSE paid + 1
        ELSE UNCHANGED <<paid, attempts>>
Once == paid <= 1
====
```

Save the following as `Refunds.cfg`. Run once with `FALSE` and once with
`TRUE` using [TLC from TLA+ 1.8.0](https://github.com/tlaplus/tlaplus/releases/tag/v1.8.0).

```text
CONSTANT deduplicate = FALSE
INIT Init
NEXT Next
INVARIANT Once
```

```console
$ java -XX:+UseParallelGC -cp tla2tools.jar tlc2.TLC -workers 1 -seed 1 -config Refunds.cfg Refunds
```

Measured twice with OpenJDK 21.0.13.1. Without deduplication, TLC reported
the sequence `(attempts, paid) = (0,0), (1,1), (2,2)` and a violation of
`Once`. With deduplication, it visited three distinct states and found no
violation. That result assumes the check and payment happen atomically.
A crash between paying and recording the payment, two racing workers and
expiry of a payment key all need more states. A real integration also needs
evidence that the provider honours the key.

## One encoding, two solvers

Would switching solvers remove the need to trust Sequent's Elixir evaluator?
We gave [Z3](https://github.com/Z3Prover/z3) 5.5.0 the exact SMT-LIB that
Sequent sent to cvc5. The [proof notebook](../../notebooks/inside-a-proof.livemd)
reads an integer function that returns zero on negative input and otherwise
returns its argument. For the edit, return `-1` on negative input. Leave
the two bounds alone.

| Code | Bound | Sequent engine with cvc5 and Ethos | Z3 on the negated bound | VM witness against the bound |
|---|---|---|---|---|
| Original | `>= 0` | `proved` | `unsat` | None |
| Original | `> 0` | `open` | `sat` | `0 → 0` |
| Edited | `>= 0` | `open` | `sat` | `-1 → -1` |
| Edited | `> 0` | `open` | `sat` | `0 → 0` |

To repeat, run the notebook through the proof cell for each version.
Write each element of `questions` to its own file with `File.write!/2`.
Each already ends in `(check-sat)`. Run `z3 -T:5 rlimit=2000000 -smt2 file.smt2`.
We used Sequent's defaults of 200,000 search steps and 2,000,000 certificate
steps. Resource units differ between solvers.

Measured in two fresh runs. The four files matched byte for byte between
runs. Ethos checked the first case each time. The three `open` entries are
internal solver results. We ran the function on `-1`, `0` and `1` to check
the examples separately. We checked no Z3 proof. Agreement on the same
formula cannot reveal a shared translation error.

### A second check in Lean

We also ran the four cases twice as full contracts and Lynx laws. Unlike
the refund table, the input here ranges over all integers. Use
`@spec available(integer()) :: integer()`, a common function head and
`@ensures result >= 0` or `@ensures result > 0`. Sequent proved the first
case and refuted the other three with the calls above. For Lynx we used
`law balance(cents)` with `requires: is_integer(cents)`, the corresponding
bound on `available(cents)` and this proof.

```text
  simp [«balance:requires/1», Erlang.erlang.«is_integer/1»] at requires
  cases cents <;> simp_all [«balance:ensures/1», «available/1», Erlang.erlang.«</2», Erlang.erlang.«>=/2»]
  rename_i n
  by_cases h : compare n 0 = .lt <;> simp [h]
```

Lean accepted the first law. The other three had unsolved goals. We kept
the proof fixed across edits, so a failed tactic cannot by itself
distinguish a broken function from a proof that needs rewriting.

## What overlaps on the BEAM

### Lynx is the closest alternative

[Lynx 0.4.0](https://hexdocs.pm/lynx/0.4.0/Lynx.html) translates compiled
Erlang and Elixir and the dependencies it follows into Lean. A law can
reason about returned values, exceptions and termination. A kernel proof
can still be about the wrong program if the translation or the OTP model
is wrong. Read the [embedding design](https://dashbit.co/blog/formally-verifying-erlang-elixir-programs-with-lean)
before relying on a built-in or a cut-off dependency.

The [GenServer work](https://dashbit.co/blog/model-checking-genservers-with-lynx)
changes the comparison in R.06. Our experiment above covered the sequential
case only. The following capabilities come from the release documentation.

| Clients and turns | What Lynx offers | Decision |
|---|---|---|
| Both bounded | Automatic exploration with `lynx_check` and failing traces with `lynx_counterexample` | Try this first for interleavings of real OTP callbacks. Record both bounds. |
| Fixed clients, arbitrarily many turns | Automated checking with `trust: :native` for this mode, including progress properties | Report the extra trust in compiled evaluation. Keep it separate from kernel-only proofs. |
| Both unbounded | Inductive invariants over runs | Budget for a proof author and explicit environment assumptions. |

Our test needed a Lean proof. Extrapolating from it to all Lynx use would
miss the automatic cases. Conversely, we found no documented Lynx command
that reproduces Sequent's combination of typespec sweeps, automatic contract
search, VM replay and comparison with a Git revision.

### What else to use

Versions below are those of the Hex packages whose documentation we read.
The recommendation in the last column depends on the property at issue.

| Tool | What goes in and what comes out | Where it helps |
|---|---|---|
| [Elixir types](https://hexdocs.pm/elixir/gradual-set-theoretic-types.html), Dialyzer, [eqWAlizer](https://github.com/WhatsApp/eqwalizer) and [Gradualizer](https://hex.pm/packages/gradualizer/0.2.0) | Compiler or analyser diagnostics. The latter two target Erlang. | Keep these checks for type errors. Well-typed payments can still go to the wrong customer. |
| [Bond 1.19.0](https://hex.pm/packages/bond/1.19.0), [Hammox 1.0.0](https://hex.pm/packages/hammox/1.0.0) | Contract checks on executed calls, including behaviour callbacks and mocks in Hammox | Exercise the actual adapter with malformed replies. |
| [StreamData 1.4.0](https://hex.pm/packages/stream_data/1.4.0), [PropCheck 1.5.0](https://hex.pm/packages/propcheck/1.5.0), [CutEr](https://github.com/cuter-testing/cuter) | Generated tests and shrinking, or concrete and symbolic execution of Erlang to find new paths | Seek failing inputs in parsers and code outside Sequent's model. Preserve the smallest failing test. |
| [Concuerror](https://github.com/parapluu/Concuerror) | Explores schedules of Erlang tests | Look for a race in a small runnable scenario. Record the exploration bounds and OTP support. |
| [TLX 0.5.3](https://hex.pm/packages/tlx/0.5.3) | An Elixir DSL for TLA+ and PlusCal with TLC integration | Design a retry protocol before implementing it. |
| [Victoria 0.2.0](https://hex.pm/packages/victoria/0.2.0), [TLA Connect 0.1.0](https://hex.pm/packages/tla_connect/0.1.0), [Pitia 0.1.1](https://hex.pm/packages/pitia/0.1.1) | Replay Apalache traces or derive state-machine tests from a supported TLA+ subset in Pitia | Connect a design to actual calls. Review how each abstract action maps to a concrete event. |
| [Theoria 0.8.0](https://hex.pm/packages/theoria/0.8.0), [SemanticVerifier 0.1.3](https://hex.pm/packages/semantic_verifier/0.1.3) | Proof terms for a domain logic, or Z3 queries for FrameNet semantic IR | Useful when the application owns the language of rules. Both require a mapping from ordinary Elixir. |
| [Zee3 0.6.0](https://hex.pm/packages/zee3/0.6.0), [ExSMT](https://github.com/tsutsu/ex_smt), [ATP Client 0.8.5](https://hex.pm/packages/atp_client/0.8.5), [ATP MCP 0.8.0](https://hex.pm/packages/atp_mcp/0.8.0) | Solver bindings, formula construction or access to local and remote provers | Useful for integrations. The caller still owns the encoding, disclosure policy and validation of results. |

[ExTLA](https://github.com/dcoai/extla) also deserves a trial for an agent
workflow. Its Elixir model describes transitions, it reports a shortest
violating trace within bounds, and it can check conformance. Start there
when the team wants the state model itself in Elixir. For each of these
tools, distinguish an explored model, an observed execution and a theorem
about the translated implementation.

## What to run outside the BEAM

### Rattle and AnTT

[Rattle](https://github.com/anthropics/rattle) goes further down the stack
for its own programs. It gives meaning to its intermediate representation
and connects compilation to a model of x86-64 Linux execution. Its
[AnTT proof assistant](https://github.com/anthropics/rattle/blob/main/antt/docs/overview.md)
checks proof terms in a dependent type theory. The project describes itself
as an unmaintained research preview. Its
[threat model](https://github.com/anthropics/rattle/blob/main/rattle/docs/THREAT_MODEL.md)
matters when considering generated code.

Sequent has no Rattle dependency, AnTT invocation or native binding.
[R.04](R.04-engine-choice.md) records prototype trials, including a signed
integer law on which AnTT hit an internal limit. We did not repeat those
trials. That one result says little about expressiveness. The decisive
difference is the program being proved. Calling AnTT through a port would
still require a semantics for Elixir terms, exceptions, protocols and
recursion, and a justification for translating compiled clauses to it.

If the goal were to prove a new native component down to executable code,
Rattle's design would be directly relevant. For an existing BEAM function,
Lynx already addresses much of the translation problem.

### Engines and proof checkers

| Candidate | Integration and evidence | Decision for Sequent |
|---|---|---|
| [cvc5](https://cvc5.github.io/docs/latest/proofs/output_cpc.html) and [Ethos](https://github.com/cvc5/ethos) | Send SMT-LIB over a port. A fresh process produces a CPC proof. Ethos checks it against the reference problem and pinned rules. | Keep this path. Include proof production and checking in any cost comparison. |
| [Z3](https://microsoft.github.io/z3guide/programming/Proof%20Logs/) | Accepts the same questions in this experiment. Its proof logs need their own checking path. | Useful for differential tests and candidate inputs. Replay examples on the VM. Never count an unchecked `unsat` as a proof. |
| [Pathos](https://github.com/daniel-larraz/pathos) and [Carcara](https://github.com/ufmg-smite/carcara) | Rust checkers for CPC and Alethe respectively. Pathos documents that it ignores `reference` and `include`. Carcara would need a different proof format. | Recheck a sample offline. Before replacing Ethos, demonstrate rejection of a valid proof for a different question and of incomplete steps. |
| [Lean](https://lean-lang.org/doc/reference/latest/Elaboration-and-Compilation/) and [Lean4Checker](https://github.com/leanprover/lean4checker) | Run a separate Lean process over a translated theorem. Lynx can export elaborated proofs with `LYNX_EXPORT`. | First reproduce a difficult induction independently in Lynx. Replaying a theorem that assumes the conclusion of the induction would buy nothing. |
| [Why3](https://www.why3.org/) and [Dafny](https://dafny.org/latest/DafnyRef/DafnyRef) | Generate verification conditions from a program written in their language. A port can run the tools on a model. | Consider Why3 for an experiment with several provers. Account for a second translation, preconditions, termination and partial operations. |
| [Verus](https://github.com/verus-lang/verus) and [Kani](https://github.com/model-checking/kani) | Verify Rust with specifications or model-check a Rust harness with explicit bounds. | Good fits for a Rust worker someone already maintains. The Elixir caller, wire format and any foreign interface still need tests. |

### Protocols and probabilities

[Maude](https://maude.cs.illinois.edu/) uses equations and rewrite rules.
Search can find a path to a bad state. Its [LTL checker](https://maude.cs.illinois.edu/manual/maude-manualch12.html)
can ask about behaviour along paths. A BEAM wrapper can make requests
convenient. The modeller must still relate the rewrite rules to the deployed
system. A bounded search that finds nothing only covers the region explored.

[TLC](https://github.com/tlaplus/tlaplus) explores concrete states.
[Apalache](https://apalache-mc.org/docs/apalache/index.html) can encode
bounded TLA+ executions symbolically. [Spin](https://spinroot.com/spin/whatispin.html)
is another option for a Promela model of communicating processes. Use a
separate process for each tool. Save the model, configuration, bounds, search
mode and failing trace. Before acting on a trace, reproduce the relevant
actions against the implementation.

[PRISM](https://www.prismmodelchecker.org/manual/Main/AllOnOnePage) and
[Storm](https://www.stormchecker.org/) can compute probabilities under a
specified stochastic model. For example, the probability of two failed
attempts is `p²` if failures are independent and each has probability `p`.
A persistent outage can invalidate both assumptions. To reason about a real
model service, measure its failures separately and vary the dependence
assumptions. Treat a consequence of a supplied distribution as conditional
on that distribution.

### Ports, drivers and NIFs

A port can start an executable written in C, C++, Rust or another language.
The operating system process boundary matters more than the language.

| Mechanism | Failure and operating cost | Choice |
|---|---|---|
| [External port](https://www.erlang.org/doc/system/ports.html) | A worker can exit without taking the VM with it. Startup, framing and cancellation cost work. | Keep search sessions alive. Give each certificate a fresh process. Stop a stuck worker and report `aborted`. |
| [NIF](https://www.erlang.org/doc/system/nif.html) or linked-in port driver | Native code shares the VM address space. A dirty scheduler moves long work off normal schedulers but cannot contain a native crash. | Reject for the solver and checker. A C port program and a linked-in driver have different failure modes. |
| [C node](https://www.erlang.org/doc/system/cnode.html) or service | Separate process with distribution or RPC, version negotiation and handling for unavailable peers. | Consider only if deployment requires an independently managed service. Keep the ordinary check local and offline. |

[R.12](R.12-separate-program-or-inside-the-vm.md) measured 140 questions on
its benchmark machine. Median sequential search took 3.1 ms through a
persistent port and 2.6 ms through a NIF. With four concurrent requests the
figures were 2.8 and 2.9 ms. One deeply nested input took down the VM in
the NIF experiment. These are historical measurements, not timings of the
new examples. Moving a solver into the VM would not reduce the
[trusted parts](../specs/SQ.06-soundness-gates-and-trust.md#trusted-parts)
of the Elixir proof.

## A policy change an agent can review

A print shop accepts signed jobs of up to ten copies unless the queue is
paused. The proposed change allows eleven to twenty copies when an adviser
approves. Sign-off and the pause still apply. A comparison that requires
identical behaviour would reject the requested feature. A check for new
permissions alone could miss the loss of an existing one.

The law below describes the **entire permitted change**. It compares the
candidate with the union of the old policy and the approved extension.

```elixir
defmodule PrintDesk do
  use Sequent, check: :contracts

  def before_change(signed, paused, copies) do
    signed and not paused and copies <= 10
  end

  def after_change(signed, paused, copies, advice) do
    signed and not paused and (copies <= 10 or (copies <= 20 and advice == :approve))
  end

  law only_approved_extension(signed :: boolean(), paused :: boolean(),
        copies :: pos_integer(), advice :: :approve | :review | :deny | :unavailable) do
    after_change(signed, paused, copies, advice) ==
      (before_change(signed, paused, copies) or
        (signed and not paused and copies in 11..20 and advice == :approve))
  end
end
```

### Measured on the same edits

We ran each version twice with Sequent at `4d65143` and Lynx 0.4.0. We also
wrote two equivalent policies in Cedar and checked each independent edit
twice with the [experimental Cedar CLI 4.16.0](https://github.com/cedar-policy/cedar/releases/tag/cedar-policy-cli-v4.16.0)
and cvc5 1.5.0. Cedar's `Long` has a fixed width. Elixir integers have no
such bound. The examples below are all within the common domain.

| Change | Sequent verdict or failing call | Lynx with our Lean proof | Cedar SymCC |
|---|---|---|---|
| As proposed | `proved`, exit 0 | Proof accepted | Equivalent |
| Let approval bypass sign-off and pause | `true, true, 1, :approve` | Open goal | Unsigned, 20, approve |
| Keep the old cap | `true, false, 11, :approve` | Open goal | Signed, 11, approve |
| Raise the cap to 21 | `true, false, 21, :approve` | Open goal | Signed, 21, approve |
| Treat anything except denial as approval | `true, false, 11, :unavailable` | Open goal | Signed, 20, unavailable |
| Make that last edit in **both** code and law | New law `proved`, **exit 2** | New proof accepted | Not run |

In the four middle rows Sequent returned `refuted` with exit 1. Each tuple
lists the arguments to `PrintDesk.only_approved_extension/4` that returned
`false`. Cedar synthesized a request for each mismatch. Its CLI exited 0
both for equivalence and for a reported difference in these runs. A wrapper
must read the answer. Lynx failed to close our proof on each changed
implementation. We make no claim that Lynx cannot find examples by another
method.

In the last row the two verifiers proved exactly what they were asked.
The patched law also permitted an unavailable adviser. Sequent's separate
review check rejected the changed declaration. An external check on
reviewed files can serve this purpose with any prover. Protect the reference
implementation as well. A change to the body of `before_change/3` alone
would escape a declaration digest.

### Checking the witnesses against the original requirement

We also ran each Elixir implementation against a separate calculation.
For signed jobs on an active queue, the limit is 20 on approval and 10
otherwise. Run every combination of both flags, the four recommendations,
and counts 1 through 22 plus 9,223,372,036,854,775,807. That gives 368
requests per implementation. The largest count is the upper end of
Cedar's signed integer range.

| Version | Decisions that differed from the calculation |
|---|---:|
| Original proposal | 0 |
| Bypass sign-off and pause | 60 |
| Keep the old cap | 10 |
| Raise the cap to 21 | 1 |
| Accept any advice except denial | 20 |
| Change both code and law | 20 |

We checked the witnesses from both Sequent and Cedar against the original
requirement. Every one exposed a difference. The sample also shows the
cost of weakening the law. In the last row, the proof held while the
policy would have allowed 20 jobs the shop meant to hold.

### How to repeat the comparison

1. Run `mix sequent --fresh --format json` on the original. Record the last
   object's `claims_digest`. Keep it fixed for each run of
   `mix sequent --fresh --format json --expect-claims "$REVIEWED_CLAIMS"`.
   All six pairs of JSON streams matched byte for byte.
2. In Lynx use `LYNX_CACHE=0` and `mix test --seed 0`. We used the law below.
   In the variants with `!=` we added the translated inequality to the
   simplifier. We changed no assumed input. In the old-cap variant we kept
   the argument in use with `advice != :other`, true throughout its domain.
3. For Cedar use the schema and the two policy sets below. Use the same
   edits as in Elixir. For the old cap, keep just the first reference rule.
   Check the returned context against the application before accepting it
   as a failing call.

```elixir
defmodule PrintDeskTest do
  use ExUnit.Case
  use Lynx.Case

  def before_change(signed, paused, copies) do
    signed and not paused and copies <= 10
  end

  def after_change(signed, paused, copies, advice) do
    signed and not paused and (copies <= 10 or (copies <= 20 and advice == :approve))
  end

  laws "extension" do
    law extension(signed, paused, copies, advice),
      requires: signed in [true, false] and paused in [true, false] and is_integer(copies) and copies > 0 and
                advice in [:approve, :review, :deny, :unavailable],
      ensures: after_change(signed, paused, copies, advice) ==
                (before_change(signed, paused, copies) or
                (signed and not paused and copies in 11..20 and advice == :approve)),
      proof: ~LEAN"""
      simp [«extension:requires/4», Erlang.erlang.«is_integer/1»] at requires
      have choices : (signed = .atom "true" ∨ signed = .atom "false") ∧
          (paused = .atom "true" ∨ paused = .atom "false") ∧
          (advice = .atom "approve" ∨ advice = .atom "review" ∨
           advice = .atom "deny" ∨ advice = .atom "unavailable") := by grind
      cases copies <;> simp at requires
      rename_i n
      clear requires
      rcases choices with ⟨rfl | rfl, rfl | rfl, rfl | rfl | rfl | rfl⟩ <;>
        simp [«extension:ensures/4», «before_change/3», «after_change/4», Erlang.erlang.«=</2»,
          Erlang.erlang.«>=/2», Erlang.erlang.«==/2», Erlang.erlang.«not/1», Erlang.erlang.«is_integer/1»]
      all_goals
        by_cases small : n ≤ 10
        · simp [Std.isLE_compare, small]
        · have lo : 11 ≤ n := by omega
          by_cases hi : n ≤ 20 <;> simp [Std.isLE_compare, Std.isGE_compare, small, lo, hi]
      """
  end
end
```

```text
entity Editor;
entity Job;
action print appliesTo {
  principal: Editor,
  resource: Job,
  context: { signed: Bool, paused: Bool, copies: Long, advice: String }
};
```

Reference policy in `reference.cedar`

```text
permit(principal, action, resource) when {
  ["approve","review","deny","unavailable"].contains(context.advice) &&
  context.signed && !context.paused && context.copies > 0 && context.copies <= 10
};
permit(principal, action, resource) when {
  ["approve","review","deny","unavailable"].contains(context.advice) &&
  context.signed && !context.paused && context.copies > 10 && context.copies <= 20
    && context.advice == "approve"
};
```

Candidate policy in `normal.cedar`

```text
permit(principal, action, resource) when {
  context.copies > 0 &&
  ["approve","review","deny","unavailable"].contains(context.advice) &&
  context.signed && !context.paused && (context.copies <= 10 ||
    (context.copies <= 20 && context.advice == "approve"))
};
```

```sh
cedar symcc --schema schema.cedarschema --principal-type Editor \
  --action 'Action::"print"' --resource-type Job --counterexample \
  equivalent --policies1 reference.cedar --policies2 normal.cedar
```

### When a policy engine is the better choice

[Cedar's symbolic compiler](https://github.com/cedar-policy/cedar/tree/main/cedar-policy-symcc)
already checks implication, equivalence and disjointness. Its
[Lean specification](https://github.com/cedar-policy/cedar-spec/tree/main/cedar-lean#verified-properties)
includes proofs about symbolic compilation. Distinguish those theorems
from validation of the Rust binary, the supplied schema and the application's
mapping to entities. [ExCedar](https://hex.pm/packages/ex_cedar/0.1.2) offers
Elixir bindings via a precompiled NIF. We ran the CLI and made no assumption
that the NIF exposes symbolic analysis. If a team already writes Cedar,
analyse its policies in Cedar. Translating them to Elixir for this check
would add another way to get the policy wrong.

[AWS IAM Access Analyzer](https://docs.aws.amazon.com/access-analyzer/latest/APIReference/API_CheckNoNewAccess.html)
already compares a proposed policy with a reference for new access.
[AgentCore](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/policy-validation-overview.html)
offers schema and semantic checks for policies on tools.
[OPA](https://www.openpolicyagent.org/docs/policy-testing) and
[OpenFGA](https://openfga.dev/docs/modeling/testing) provide tests for
Rego policies and relationship models respectively. Choose the tool that
reads the actual source of authority. Sequent earns its place here when
the decision really lives in an Elixir function.

## A review policy for coding agents

A model can propose a patch, try to prove a law, or supply an input to
the application. Treat those roles separately. The following is a
recommended CI workflow. Sequent checks the claims. The team owns the
reviewed baseline and the decision to merge.

```mermaid
flowchart TD
    A["Reviewer approves the law and reference code"] --> B["Save the declaration digest outside the patch"]
    B --> C["Run the candidate with the reviewed digest"]
    C --> D{"Complete report and same declarations?"}
    D -->|No| E["Review the change in scope or repair the run"]
    D -->|Yes| F{"Every required claim proved?"}
    F -->|Yes| G["Review the remaining assumptions and effects"]
    F -->|Refuted| H["Replay the failing call and fix the code"]
    F -->|Other| I["Inspect the open case or missing evidence"]
    H --> C
```

- In a trusted build, review the actual properties, helper bodies, input
  types, dependencies and compiler. Keep the approved baseline under
  separate control. Run the proposed code only where it is appropriate to
  execute its Mix configuration, macros and trials.
- Use the [reviewed claims option](../../README.md#check-a-patch-from-a-coding-agent).
  Verify the process exit code and final `"claim": "run"` record. Require
  `question` equal to `check`, `claims_match` equal to true, a nonempty
  expected inventory, and a `proved` result for each required claim.
  Reject incomplete output. Record the revision, tool versions, settings,
  budgets and report. This report is not an independently replayable proof.
- On the refund example, removing both `use Sequent` and the contract
  left an ordinary check with exit 0 and `verdicts: {}`. With an expectation
  the same edit exited 2. Weakening or removing only the postcondition also
  exited 2. An implementation rewrite passed and a wrong payment exited 1.
- Keep sweeps, explanations and revision comparisons separate. A sweep
  needs `--strict` to fail on findings. A successful explanation can
  describe a refutation. [R.17](R.17-comparing-versions-held-out.md#measured-again)
  reports `same` for only 2 of 115 edits in small held-out commits.
  An agent should never approve a refactor just because it found no difference.

## Where Jev fits

[TypeSafe Jev](https://docs.typesafe.ai/introduction) answers typed
questions. A choice can recommend one of a fixed set of actions, a score
can rank a queue, and a Noul question can estimate a yes probability.
[Confidence](https://docs.typesafe.ai/confidence) describes the returned
distribution. It does not establish that the answer is correct on the
shop's orders.

### What we tested with the Elixir client

We ran this script with [jev 0.2.3](https://hex.pm/packages/jev/0.2.3).
It uses the client to construct and decode synthetic responses. It makes
no inference request. The threshold is an example chosen to exercise the
boundary.

```elixir
Mix.install([{:jev, "== 0.2.3"}])

questions = Jev.questions(action: {"Recommend a refund?", %{approve: nil, review: nil, deny: nil}})
label = fn
  %{action: action, confidence: %{action: c}}
  when action in [:approve, :review, :deny] and is_number(c) and c >= 0.8 and c <= 1 ->
    action

  _ ->
    :unavailable
end

for {action, c} <- [approve: 0.99, review: 0.9, deny: 0.9, approve: 0.79, approve: 0.8] do
  body = Jev.Test.body([action: action, confidence: %{action: c}], questions)
  IO.inspect({action, c, label.(Jev.reply(body, questions))})
end

empty = Jev.Test.body([], questions)
IO.inspect({:empty, label.(Jev.reply(empty, questions))})
IO.inspect({:timeout, label.({:error, :timeout})})
```

The three high-confidence replies kept their labels. At 0.79 the adapter
returned `:unavailable` and at 0.80 it returned `:approve`. An empty answer
and a simulated timeout both became `:unavailable`. Test malformed payloads
and decoder errors at the transport boundary as well. Never create an atom
from provider text. The refund proof starts **after** this mapping. It
does not cover floating-point arithmetic, the decoder or the network.

[Laya](https://huggingface.co/convaiinnovations/laya), [kev](https://github.com/jaredpalmer/kev)
and [decider](https://github.com/Mapika/decider) are candidates for a
self-hosted comparison. We read their descriptions and ran none of the
models. For each, check the exact response schema and label mapping.
Re-evaluate thresholds on labelled examples from the intended workload.
Track erroneous approvals, erroneous refusals, abstentions, timeouts and
cost separately. Evaluate the final action after retries. One request
retried several times still represents one customer decision.

### Three different claims about a model

| Claim | Appropriate evidence |
|---|---|
| No recommendation can override a pause. | Quantify over **every** label, including failure, in a law on the deterministic policy. |
| Changing the model leaves every decision unchanged. | Hold the trusted inputs fixed and compare two arbitrary labels. The print example fails this stronger claim at 11 copies. |
| The adviser rarely approves a bad request. | A labelled sample, a declared population and a statistical procedure. Track model, prompt, thresholds and distribution changes. |

The distinction is important. A new model can change the number of jobs
printed while leaving the pause invariant intact. If total independence
is required, let the model order a review queue and keep its answer out
of the authorization decision.

### Assistance with proofs

A generative model could propose a lemma. A decision model could pick
which of a finite set of candidate lemmas to try first. In both cases the
ordinary checker must re-establish the original obligation from source.
If the provider is unavailable, the deterministic search still works.
A fixed temperature alone cannot make a hosted model replayable.

[Hint search](../specs/SQ.10-model-assisted-hints.md) and
[statistical estimates](../specs/SQ.11-statistical-estimates.md) are
drafts. Sequent currently calls no provider. For the proposed hint
experiment, compare unassisted search, a fixed ordering, a model ranking
and generated lemmas under the same counted proof budget. Keep accepted
hints as reviewed data. Measure additional checked claims and regressions,
including the cost of checking failed suggestions.

## What agent research changes

We read the following abstracts. We did not reproduce their experiments.
The right column lists our proposed tests.

| Prior work | Test for Sequent |
|---|---|
| [LeanDojo](https://arxiv.org/abs/2306.15626) and [Laurel](https://arxiv.org/abs/2405.16792) explore proof search and intermediate assertions. | Give a model a way to suggest evidence while keeping the claim fixed. Replay offline. |
| [VerusEval](https://arxiv.org/abs/2610.26464) and [Verus-SpecGym](https://arxiv.org/abs/2605.26457) study the gap between a checked proof and a faithful specification. | Include always-refuse implementations, omitted cases and a patch that edits the contract too. |
| [Pre-QED](https://arxiv.org/abs/2611.15207) asks how much an environment specification actually covers. | Check the validator and its caller. Count missing inputs and preconditions that exclude the failing example. |
| [Progent](https://arxiv.org/abs/2504.11703) and [solver-aided tool policies](https://arxiv.org/abs/2603.20449) address constraints on actions. | Check that the host enforces authorization before an effect, even when the model recommends otherwise. |
| [CaMeLoT](https://arxiv.org/abs/2609.18674) and [verification over operational data](https://arxiv.org/abs/2608.03609) consider plans and evolving state. | Exercise a sequence with retries, cancellation and a stale approval. Proving one decision cannot settle it. |
| [Side-effect-aware evaluation](https://arxiv.org/abs/2610.34167) distinguishes task success from unintended actions. | Count both missing required actions and additional effects. Preserve the trace when the final state alone hides the difference. |
| [Time-uniform confidence sequences](https://arxiv.org/abs/1810.08240) address inference under repeated looks at the data. | Predeclare the stopping rule and validate its assumptions. The paper does not review Sequent's proposed estimator. |

## Decision and release status

**Keep the automatic checker. Hold the release.** The most promising use
is review of an intentional policy change in existing Elixir. Ask which
requests changed, whether the change was authorized, and whether a required
action disappeared. Preserve the failing call for the next edit. This also
works for deterministic code with no model in sight.

The small examples give Sequent an advantage in the amount of proof code
we wrote and in returning executable counterexamples. They establish no
general lead over Lynx. Lynx handles classes of concurrent programs outside
Sequent's scope. Cedar already solves the policy comparison problem when
the policies are in Cedar. Replacing cvc5 with another solver would address
neither distinction.

Before release, run a comparison on independently chosen properties. Give
the tools the same requirements and document differences in domains and
assumptions. Include ordinary errors, delegation, changes in allowed actions,
integer totals, recursion and a multi-step workflow. Keep the reviewer and
reference implementation independent of the patch. Publish failures to
compile, open cases, incorrect answers, reproducible witnesses, proof effort,
warm timings and memory. Report concurrent work separately. An unsupported
case counts as unanswered.

If Lynx can deliver the same automatic feedback with equal or better coverage
and trust, favour a thin Elixir workflow around Lynx. If the requirement
is native policy analysis, compare Cedar directly. If errors come from our
translation or induction, fix or replace that layer before extending search.
The [release criteria](../tasks/sequent-tasks.md#release-criteria) still apply.
