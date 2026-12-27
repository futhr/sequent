---
sequent:
  id: "R.23"
  topic: "What a counterexample shows"
  category: research
  status: complete
  created: "2026-12-27"
  updated: "2026-12-27"
  decision: adopted
  tags: ["elixir", "lynx", "counterexamples", "agents", "concurrency"]
---

# R.23 - What a counterexample shows

Two visitors saw room for one more press. Both pressed. A display that
should stop at 38,017 showed 38,018.

Lynx found the order of the calls. Sequent found a bad pair of arguments
to the callback. Its example started with an earlier reading of zero.
Neither visitor could have seen zero in this run.

Both answers were correct. A reviewer needs to know which question each
one answers before deciding what to change.

## Which tool should investigate a change?

Start with the claim that matters to the caller. Use Sequent for an
input-output rule on a pure function. Use Lynx to explore the order of
OTP calls when the order is the question. If a sequence is already known,
replay it on the application. An ordinary regression test may be enough.

The [first comparison](R.22-verification-for-elixir-agents.md) left open
how useful the two tools are when the implementation and the contract are
both written in Elixir. Here we gave both tools the same arithmetic and
callback questions. We also tried each tool's approach to the two visitors.
Those last two tasks have different inputs and must be scored separately.

## One display and two visitors

This is an original development exercise. The initial count is 38,016.
The display must advance once and stop at 38,017. Checking only the upper
bound would accept a broken button that never advances.

```elixir
defmodule Counter do
  def bump(n), do: if(n < 38_017, do: n + 1, else: n)
end

defmodule Display do
  use GenServer

  def init(n), do: {:ok, n}
  def handle_call(:read, _, n), do: {:reply, n, n}
  def handle_call({:press, _seen}, _, n), do: {:reply, :ok, Counter.bump(n)}
end
```

Each visitor calls `:read` and then `{:press, seen}` once. Test these edits
individually, starting from the original each time.

| Version | Change |
|---|---|
| Current | Keep the code above |
| Inclusive | Change `<` to `<=` |
| Frozen | Return `n` from `bump/1` |
| Stale | Change `_seen` to `seen` and update the count with `n + (Counter.bump(seen) - seen)` |

The stale version adds an increment computed from a previous reading to
the current count. It has the correct helper. It works when one visitor
finishes before the next arrives.

### What the BEAM did

We enumerated all 38,018 inputs from 0 through 38,017 and compared the
helper with `min(n + 1, 38_017)`. We also started a fresh GenServer for
each of the six possible orders of the two visitors' calls. In each
order we recorded each visitor's reading, sent it back on the press,
checked the upper bound after each press and required the final count to
equal 38,017. There was no scheduler sampling. We drove the six orders
explicitly from one process. The callbacks ignore the sender.

| Version | Wrong helper values | Failed orders out of six | Final values |
|---|---:|---:|---|
| Current | 0 | 0 | 38,017 |
| Inclusive | 1 | 6 | 38,018 |
| Frozen | 38,017 | 6 | 38,016 |
| Stale | 0 | 4 | 38,017 and 38,018 |

For a direct replay, call the visitors A and B. Use AABB, ABAB, ABBA,
BAAB, BABA and BBAA. The first occurrence of a letter reads. The second
presses. ABAB, ABBA, BAAB and BABA expose the stale update.

### The two shared questions

1. Given `n` in `0..38_017`, does the helper return `n` at the limit and
   `n + 1` everywhere below it?
2. Given `0 <= seen <= n <= 38_017`, does the press callback reply `:ok`
   with that same expected count? We used `nil` for the ignored sender.
   This checks a direct function call. The actual GenServer runs above
   supplied real senders.

The Sequent version used the following laws. The second deliberately
accepts a wide range of previous observations.

```elixir
defmodule Single do
  use Sequent, check: :contracts

  law press(n :: 0..38_017) do
    Counter.bump(n) == if(n == 38_017, do: n, else: n + 1)
  end

  law update(n :: 0..38_017, seen :: 0..38_017) do
    seen > n or
      Display.handle_call({:press, seen}, nil, n) ==
        {:reply, :ok, if(n == 38_017, do: n, else: n + 1)}
  end
end
```

We ran these as separate law modules. In Lynx we used integer and range
preconditions and the same expected value. We wrote a Lean proof for each
law in the current version. Each proof simplifies the precondition, splits
on the integer representation, unfolds the translated functions, then
splits on whether the count equals the limit. We reused the scripts on
each edit. An open goal records a failed proof attempt. It cannot establish
a counterexample.

| Version | Sequent helper | Lynx helper | Sequent callback | Lynx callback |
|---|---|---|---|---|
| Current | Proved | Proved | Proved | Proved |
| Inclusive | Refuted at 38,017 | Open | Refuted at (38,017, 0) | Open |
| Frozen | Refuted at 0 | Open | Refuted at (11,975, 11,441) | Open |
| Stale | Proved | Proved | Refuted at (38,017, 0) | Open |

Sequent replayed all five distinct failing claim and edit combinations on
the VM. The example for the stale callback is valid for the written domain.
It does not show that the two visitors can reach the bad state from 38,016.

### Who finds the order?

[Lynx](https://github.com/josevalim/lynx) can model both the server and
the clients. We compiled a `Lynx.Client` with a single turn. Its state was
the server PID. It made the two calls with `:infinity` timeouts and returned
`{:ok, panel}`. We used the following law inside `use Lynx.Case`.

```elixir
laws "two visitors" do
  def full?([%{state: n}]), do: n == 38_017

  server_law complete,
    servers: [panel: {Display, 38_016}],
    clients: [visitor: {Visitor, nil}],
    instances: 2,
    turns: 1,
    invariants: [panel: state <= 38_017],
    ensures: full?(servers.panel),
    proof: ~LEAN"""
    first | lynx_check (depth := 16) | lynx_counterexample (depth := 16)
    """
end
```

Lynx verified the current version and printed a failing schedule for each
edit. In the stale schedule the server received two reads followed by two
presses with 38,016. This corresponds to one of the four failing orders
on the real GenServer. No custom induction proof was needed for this check.

We then gave Sequent two explicit orders. Both visitors use the same code
and the server ignores their identities. The read has no effects. This
lets us represent the second visitor's reading with either the initial
state or the state after the first press.

```elixir
law finish(order :: :serial | :overlap) do
  {:reply, first, n0} = Display.handle_call(:read, nil, 38_016)
  {:reply, :ok, n1} = Display.handle_call({:press, first}, nil, n0)
  prior = if order == :overlap, do: n0, else: n1
  {:reply, second, _} = Display.handle_call(:read, nil, prior)
  {:reply, :ok, n2} = Display.handle_call({:press, second}, nil, n1)
  n1 <= 38_017 and n2 == 38_017
end
```

Sequent proved the current version. It refuted the inclusive and frozen
versions at `:serial` and the stale one at `:overlap`. We supplied the
orders and justified the reduction to two cases ourselves. This approach
would miss a failure that depended on a different message, a timeout or
the caller's identity.

## What other tools established

These measurements used the same four versions unless a row specifies a
smaller comparison. A separately written model can disagree with the code.

| Tool | What we measured | Where it helps |
|---|---|---|
| [StreamData](https://hex.pm/packages/stream_data/1.4.0) and [PropCheck](https://hex.pm/packages/propcheck/1.5.0) | At 100 trials each, sampling the full range found the frozen helper and missed the inclusive one. Sampling just 0, 38,016 and 38,017 caught both with both tools. | Include boundaries. The different sample populations explain these results better than a ranking of generators. |
| [Muex](https://hex.pm/packages/muex/0.11.3) | Its comparison mutator proposed both `>` and `<=` for the original `<`. We exercised the inclusive edit separately. | Check whether the law and tests notice a plausible edit. We did not run its full mutation suite. |
| [TLC](https://lamport.azurewebsites.net/tla/tools.html) and [ExTLA](https://github.com/dcoai/extla) 0.6.0 | Separate two-client models each checked 13 reachable states on the current rule. Both reported violations on all three edits. | Explore a protocol at design time. We used ExTLA's model checker only. |
| [TLX](https://hex.pm/packages/tlx/0.5.3) | Emitted a one-variable TLA+ model and ran TLC. The strict limit held and the inclusive limit failed. | Keep an executable TLA+ design near the Elixir code. This check covered the bound only. |
| [Maude](https://maude.cs.illinois.edu/manual/maude-manualch12.html) 3.5.1 | Searching the rewrite rules returned exactly the final values in the BEAM table. | Explore which terminal states a model permits. Check the rules against the running system separately. |
| [Victoria](https://hex.pm/packages/victoria/0.2.0), [TlaConnect](https://hex.pm/packages/tla_connect/0.1.0) and [Pitia](https://hex.pm/packages/pitia/0.1.1) | Each replayed AABB and ABAB on the callbacks. All three rejected the two broken helpers in both orders and the stale caller only in ABAB. | Check conformance to supplied traces. We supplied the actions and expected states. We did not use Apalache to generate them. |
| [Cedar SymCC](https://github.com/cedar-policy/cedar/releases/tag/cedar-policy-cli-v4.16.0) | A policy permitting an increment at the current count was equivalent to the reference. Each edit gave a different authorization decision for some input. | Compare permitted requests. The stale witness used an earlier reading of 5,249. A policy difference alone leaves reachability open. |
| [Z3](https://github.com/Z3Prover/z3) 5.5.0 and [cvc5](https://cvc5.github.io/) 1.5.0 | On hand-translated integer queries both found the three violations of the exact update. Both accepted a frozen counter under the upper bound alone. | Check the formula. Neither solver was asked to read Elixir or discover schedules. |

## Conditions and limits

We ran the exercise on Apple M5 Pro, macOS 27.2.1. Sequent at `942207d`
ran twice on Elixir 1.18.4 with OTP 27.3.4.18 and twice on Elixir 1.20.5
with OTP 29.1.2. We used `--all --fresh --jobs 1 --format json`, 400 trials
and the [default step budgets](../specs/SQ.05-proof-search.md#defaults).
Verdicts and examples agreed. In each pass across the four versions and
three laws there were four proved claims and eight refutations. Tracing
`Sequent.Engine.Certificate.check/2` recorded three accepted checks per
pass with cvc5 1.5.0 and Ethos 0.3.0. Some cases close without a solver
certificate. Counts of certificates and laws measure different things.

The other Elixir runs used 1.20.4 with OTP 29.0.4. We ran Lynx 0.4.0
with Lean 4.36.0, `LYNX_CACHE=0`, seed 0, one ExUnit case at a time
and the default kernel trust. The two-client law checks at most one turn
per client. We ran the final proof scripts twice. The helper and callback
proofs required manual work. Earlier drafts needed fixes to a translated
name, a simplification lemma and compilation of the client. We measured
neither comparative speed nor author time.

TLC used revision `52a6ba2`, Java 21, one worker and seed 1 on the
two-client model. We checked safety. Neither model established that
both clients eventually finish. We disabled deadlock checks for the
intentionally terminal states in ExTLA and TLX. Maude searched for terminal
states. The state
machines have at most four moves. The direct SMT queries used quantifier-free
linear integer arithmetic. We repeated the checks. The matching outcomes
of two short sampling runs give no estimate of a generator's detection rate.

## Decision

Keep three distinct questions in `test/sequent/display_test.exs`.
A caller can be wrong even when the helper is proved. A callback example can
be valid yet unreachable in a particular workflow. A successful replay says
only what happened for the supplied actions.

For a proposed agent edit, record the reviewed requirement, a legitimate
case that must keep working, an edit the requirement must reject and the
scope of any counterexample. Compare the effort of getting that evidence
with an ordinary boundary test and with Lynx. For a scheduling problem,
start with Lynx. For an existing protocol model, try trace replay before
writing another checker.

This result favours a focused experiment in automatic Elixir change review.
These handpicked cases cannot establish a release advantage under
[SQ.12](../specs/SQ.12-benchmarks-and-conformance.md#release-comparison).
