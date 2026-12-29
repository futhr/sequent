# Sequent architecture

Sequent checks an Elixir patch against a rule a reviewer can read. A developer
or coding agent gets the same evidence from the command line and CI. Start
with [reviewing a patch](../guides/reviewing-agent-changes.md) to follow a
policy change, or [try a refund decision](../notebooks/agent-decisions.livemd)
to see how a policy handles each possible recommendation.

The workflows below use a [discount calculation](../guides/getting-started.md#write-a-first-contract).
Can a discount ever make a price negative? One [failing call](#reproducing-a-failing-call)
on the BEAM is enough to show it can. A [proof](#checking-a-proof) must
account for every price and percentage the contract allows.

## Where to start

| Task | Read | Try |
|:-----|:-----|:----|
| Check existing code | [Getting started](../guides/getting-started.md) | [Catch an overdraft](../notebooks/first-sweep.livemd) |
| State a guarantee | [Contracts and laws](../guides/writing-contracts.md) | [Limit a discount](../notebooks/discount-contract.livemd) |
| Relate several calls | [Write a law](../guides/writing-contracts.md#relate-calls-with-law) | [Split a payment](../notebooks/split-cents.livemd) |
| Extend proof search | [Write a tactic](../guides/extensions.md) | [Prove a three-state loop](../notebooks/custom-tactics.livemd) |
| Investigate an open claim | [When the answer is unknown](../guides/when-it-says-unknown.md) | [Find an impossible input range](../notebooks/empty-range.livemd) |
| Review a change | [Compare two versions](../guides/comparing-versions.md) | [Trace a comparison](#comparing-git-revisions) |
| Inspect the evidence | [What a proof means](specs/SQ.01-scope-and-verdicts.md#what-a-proof-means) | [Follow a proof to Ethos](../notebooks/inside-a-proof.livemd) |
| Review an agent's patch | [Protect a requirement](../guides/reviewing-agent-changes.md) | [Trace the review](#checking-a-reviewed-requirement) |
| Check a policy that uses model advice | [Compare verification tools](research/R.22-verification-for-elixir-agents.md) | [Who can get a refund?](../notebooks/agent-decisions.livemd) |

The [specs](specs/README.md) define the behaviour. The [research notes](research/README.md)
record the experiments behind it. Check the [milestones](tasks/sequent-tasks.md)
for work still in progress. For a project that depends on Sequent, see the
[usage rules](../usage-rules.md).

## Find a code path

| Area | Workflows |
|:-----|:----------|
| Project | [Setup](#installing-the-tools) · [Compilation](#reading-compiled-elixir) |
| Checks | [Contracts and laws](#checking-contracts-and-laws) · [Sweep](#checking-existing-typespecs) · [Missing clauses](#finding-unhandled-results) |
| Evidence | [Trials](#reproducing-a-failing-call) · [Symbolic evaluation](#following-every-branch) · [Induction](#proving-a-recursive-claim) · [Certificates](#checking-a-proof) |
| Scope | [Reviewed requirements](#checking-a-reviewed-requirement) · [Assumptions and models](#resolving-assumptions) · [Revision comparison](#comparing-git-revisions) |
| Feedback | [Cache](#reusing-answers) · [Watch and explain](#working-after-an-edit) · [Reports and CI](#reporting-a-verdict) · [ExUnit](#running-claims-as-tests) |
| Maintenance | [Docs, benchmarks and releases](#preparing-a-release) |

The [module map](specs/SQ.01-scope-and-verdicts.md#module-map) lists the source
modules by responsibility. In HexDocs, follow a module name below to its API
and source.

## Workflows

### Installing the tools

`mix sequent.setup` needs a solver that can write proofs and a checker that
can read them. `Sequent.Engine.Pinned` selects the builds for the operating
system and CPU. `Sequent.Engine.Setup` verifies the archive before unpacking it
and checks the executable before storing it.

```mermaid
flowchart TD
    A["mix sequent.setup"] --> B{"Verified copy?"}
    B -->|Yes| E["Check a small proof"]
    B -->|No| C["Fetch the pinned archive"]
    C --> D["Check archive and binary"]
    D --> E
```

Every check verifies the tools, including local copies supplied through
`SEQUENT_CVC5` and `SEQUENT_ETHOS`. A missing or mismatched binary stops the
run. [Engine setup](specs/SQ.07-engines-and-confirmation.md#programs) describes
the pins and cache.

### Reading compiled Elixir

`Sequent.Command.Options` checks the options. `Sequent.Project` asks Mix to
compile the project, including all applications in an umbrella.
`Sequent.Settings` reads `.sequent.exs` as data. Only check projects you
[trust to compile](../SECURITY.md#what-sequent-does-on-your-machine).

```mermaid
flowchart TD
    A["Elixir source"] --> B["Mix compiles BEAM files"]
    B --> C["Read debug information"]
    C --> D["Index modules and dependencies"]
    D --> E["Select modules by file and check"]
```

A standalone check compares the contents of source files and compiled modules
with the last build it recorded. A mismatch forces a project rebuild, even if
an edit preserved the file size and timestamp. `--fresh`, `--expect-claims` and
`--pin-module` always force a project compile. Only `--fresh` also disables
the answer cache. [Watch mode](#working-after-an-edit) handles later edits
incrementally.

When you write `use Sequent`, `Sequent.Contract` captures contracts in private
functions. The compiler drops the unused functions from executable code and
keeps their definitions in debug information. `Sequent.Reader` recovers those
definitions alongside the ordinary clauses and typespecs. For a single build,
`Sequent.Current` opens the index and a `Sequent.Program` shared by the workers.
A module with missing debug information appears in the report as unreadable.

### Checking contracts and laws

For `mix sequent --all`, `Sequent.Check.run/3` starts with the claims in modules
that use Sequent. A postcondition relates a call to its result. A law can
relate several calls, such as the shares of a payment adding up to its total.

```mermaid
flowchart TD
    A["Contracts and laws"] --> B["Build typed goals"]
    B --> C["Check supporting laws"]
    C --> D["Check the claims that use them"]
    D --> E["Use proved guarantees in automatic checks"]
```

`Sequent.Goal` takes the input types and preconditions into account.
`Sequent.Laws` orders dependencies declared with `uses:` and records what each
proof relied on. A proved `@ensures` can then help the automatic checks.
`use Sequent, check: :contracts` leaves those automatic checks out.
See [how contracts are captured](specs/SQ.02-contracts-and-capture.md).

### Checking a reviewed requirement

A patch can change a contract along with the function it checks. A successful
proof would then answer a different question. In the [print shop example](../guides/reviewing-agent-changes.md),
raising the limit in both the code and the reference changes who can place
an order even though the law still holds.

```mermaid
flowchart TD
    A["Review the law and reference policy"] --> B["Save the digest outside the patch"]
    B --> C["Compile the candidate"]
    C --> D["Check the law and compute its digest"]
    D --> E{"Reviewed digest matches?"}
    E -->|No| F["Review the changed requirement"]
    E -->|Yes| G["Check each verdict and the exit code"]
```

`Sequent.ClaimSet` reads the rows from `Sequent.Index`. It includes declarations
and the selected claims. `--pin-module` adds the named module's functions and
exports, including private helpers in that module. Pin other reference modules
explicitly. `Sequent.Command` keeps each verdict intact. A mismatch turns a
successful exit into code 2. A refutation or an aborted check still fails
with its original code.

### Checking existing typespecs

`mix sequent --sweep` works without `use Sequent`. `Sequent.Sweep` selects
public functions with a typespec and checks the ways each function can exit.

```mermaid
flowchart TD
    A["Public function with a spec"] --> B["Allow inputs from the spec"]
    B --> C["Can it raise unexpectedly?"]
    B --> D["Does the result fit?"]
    C --> E["Report each claim separately"]
    D --> E
```

For example, `div(10, n)` can return an integer on every successful call and
still raise on zero. `Sequent.Errors` tracks places where a call might fail.
The [sweep rules](specs/SQ.09-developer-interface.md#the-sweep) cover functions
ending in `!`, `no_return()` and expected exceptions.

### Finding unhandled results

Suppose a lookup can return `:gone`, but the caller handles only `:ok` and
`:error`. The sweep also checks for this problem in functions without a spec.

```mermaid
flowchart TD
    A["Inspect case and with … else"] --> B["Collect possible return values"]
    B --> C["Find values without a clause"]
    C --> D["Rule out unreachable candidates"]
    D --> E["Show the caller and callee"]
```

`Sequent.Results` finds candidates in the code. `Sequent.Unhandled` asks
which can be ruled out at the call site. Add `--lost-errors` to see catch-all
clauses that swallow an error reason. These findings are leads for review.
They leave the exit code unchanged even in a strict sweep.

### Reproducing a failing call

`Discount.apply_to(1, 200)` is enough to refute the original claim. To report
it, Sequent needs evidence that the arguments fit the types, pass any
`@requires` and make the actual call fail its contract.

```mermaid
flowchart TD
    A["Examples and generated inputs"] --> C["Check the input conditions"]
    B["Solver candidates"] --> C
    C --> D["Run eligible calls on the BEAM"]
    D --> E{"Claim broken?"}
    E -->|Yes| F["Try a smaller failing call"]
    E -->|No| G["Keep looking for a proof"]
```

`Sequent.Purity` follows calls and callbacks before allowing a trial.
`Sequent.Trial` uses `Sequent.Generate` to construct inputs. `Sequent.Twin`
makes private definitions and contract expressions available for trials.
For Mix checks, `Sequent.Peer` hosts the second VM and `Sequent.Runner`
limits each call's work and memory.

A value suggested by the solver can describe a case the evaluator left open.
`Sequent.Candidate` converts it to arguments where possible. Only a failure
reproduced on the VM warrants `refuted`. See the [trial limits](specs/SQ.05-proof-search.md#defaults).

### Following every branch

Think of the argument `price` as an unknown non-negative integer.
`Sequent.Eval` follows the compiled expressions with that value in place of
a particular price. When a guard splits the path, each branch carries its own
conditions.

```mermaid
flowchart TD
    A["Symbolic arguments"] --> B["Match patterns and guards"]
    B --> C["Evaluate reachable branches"]
    C --> D["Combine possible results"]
    C --> E["Record effects and failures"]
    D --> F["Form a claim"]
    E --> F
```

`Sequent.Value` represents the result. `Sequent.State` records the conditions,
possible exceptions and external calls along the way. `Sequent.Eval.Call`
follows definitions and uses the models for known primitives.
`Sequent.Eval.ConstantFolding` handles allowed operations on literal arguments.

An unfamiliar call can return any value or fail to return. Its location goes
into the report. The [evaluation rules](specs/SQ.03-program-meaning.md) explain
how this affects a proof.

### Proving a recursive claim

For the [knapsack contract](../README.md#put-a-limit-in-a-contract), the empty
list is one case. In the other case, the function either takes the first item
or skips it. Both calls continue with the tail. That shorter list makes
induction possible.

```mermaid
flowchart TD
    A["Try the whole claim"] -->|Still open| B["Split by input shape"]
    B -->|Still open| C["Find a decreasing measure"]
    C --> D["Check smaller calls fit the claim"]
    D --> E["Prove the remaining cases"]
```

`Sequent.Induction` can assume the claim for a smaller call only when the
arguments still meet the input conditions and the measure strictly decreases
without going below zero. `Sequent.Facts.Search` can suggest supporting equations
from examples. `Sequent.Facts` has to prove an equation before using it.

If only short lists can be covered, `Sequent.Short` records the bound. A proof
up to length four leaves the general claim open.
[Proof search](specs/SQ.05-proof-search.md) gives the order and budgets.

### Checking a custom tactic

A law can ask for more starting states. A three-position dial, for
example, can start the same computation after one or two ticks.

```mermaid
flowchart TD
    A["Compile a law and its tactic plans"] --> B["Try automatic proof search"]
    B -->|Open| C["Validate the next proposal"]
    C -->|Prefixes| D["Include the original law and every allowed symbol"]
    C -->|Induction| E["Check argument types and a decreasing measure"]
    D --> F["Check the base and every step"]
    E --> F
    F -->|Confirmed| G["Name the tactic in the verdict"]
    F -->|Open| H["Try another proposal or continue normal search"]
```

`Sequent.Extension` publishes model bindings and optional host interfaces.
A decision model can rank a fixed list of steps outside a check. Only the
saved order is needed to [replay the proof](../guides/extensions.md).
No provider supplies evidence to the checker.

### Checking a proof

`Sequent.Problem` writes a question in SMT-LIB. For the discount, the question
asks whether the input conditions and a violation of the price bounds can all
hold at once. If they cannot, the bounds follow from the conditions.

```mermaid
flowchart TD
    A["Assumptions and negated claim"] --> B["cvc5 session"]
    B -->|Open| C["Try another case or input"]
    B -->|Closed| D["Request a proof from cvc5"]
    D --> E["Check the proof commands"]
    E --> F["Ethos checks the reference problem"]
    F -->|Accepted| G["Use this case in the proof"]
```

`Sequent.Engine.Session` handles search. For a closed case used in a proof,
`Sequent.Engine.Certificate` asks a fresh cvc5 process for a certificate,
checks the commands and runs Ethos with the original problem and the rules
in `priv/cpc`. Solver hints cannot become extra assumptions in that reference.
`Sequent.Engine.Command` communicates with each program through an Erlang port.

An accepted certificate establishes the solver case. Sequent still has to
translate the Elixir correctly and justify the induction. See
[what remains trusted](specs/SQ.06-soundness-gates-and-trust.md#trusted-parts)
and the [engine comparison](research/R.04-engine-choice.md).

### Resolving assumptions

A function might meet its contract only if a helper returns what its spec
promises. `Sequent.Specs` checks the supporting specs and `Sequent.Termination`
examines the calls that must finish. A supporting claim that fails can invalidate
an answer that depended on it.

```mermaid
flowchart TD
    A["List what the proof used"] --> B["Check helper claims"]
    B --> C["Resolve termination conditions"]
    C --> D["Remove settled assumptions"]
    D --> E["Report what remains"]
```

If a project supplies a [model](../guides/when-it-says-unknown.md#model-a-function-sequent-cannot-read),
`Sequent.Modelled` tries both functions on the same inputs when it can run
them safely. A mismatch invalidates dependent results. Agreement on examples
leaves the model as an assumption.

Read `proved_if` with its listed assumptions. For `proved_if_returns`, inspect
the sites where execution could stop. An impossible precondition can leave a
claim `unknown`, as the [empty range lesson](../notebooks/empty-range.livemd)
demonstrates.

### Comparing Git revisions

`mix sequent --against main` asks `Sequent.Revision` for the last common
ancestor. Add `--exact` to compare with the named revision. The earlier build
runs its own macros and configuration in a separate directory.

```mermaid
flowchart TD
    A["Earlier build"] --> C["Find edited definitions"]
    B["Current build"] --> C
    C --> D["Try both on the same inputs"]
    D -->|No difference found| E["Compare symbolic results and calls"]
    E --> F["Resolve dependencies between edits"]
    F --> G["Report the scope of each answer"]
```

`Sequent.Against.Changes` separates edits, removals, additions and spec
changes. `Sequent.Against.Trials` looks for a call that distinguishes two
versions. `Sequent.Against.Comparison` compares the results and the order of
external calls. `Sequent.Against` revisits unresolved edits and checks which
answers depend on other edited functions.

A removed public function counts as `different`. For `same`, check which
inputs or callers the proof covers. The comparison assumes both versions
finish and treats two failures as equivalent. Review `same_if` assumptions and
inspect `open` changes by hand. [Comparison rules](specs/SQ.13-same-behaviour.md)
describe the limits.

### Reusing answers

Suppose you edit a private helper in a large module. Its callers may need
another check. A sweep can still reuse answers about functions that read
none of the changed definitions.

```mermaid
flowchart TD
    A["Look up the module key"] -->|Miss| B["Check what the function read"]
    B -->|Changed| C["Build solver questions"]
    C -->|New question| D["Run the solver and checker"]
    D --> E["Store reusable results"]
```

`Sequent.Index` tracks reachable modules. `Sequent.Reads` records dependencies
on individual definitions, specs and types. `Sequent.Rows` helps update source
locations after an edit. `Sequent.Cache` and `Sequent.Store` keep results in
`_build/sequent/answers`. Aborted checks are never reused.

`--fresh` skips both reading and saving answers. See the [cache rules](specs/SQ.08-incremental-checking-and-receipts.md)
for changes that invalidate a result.

### Working after an edit

`mix sequent --watch` starts with an ordinary check. `Sequent.Watch` tracks
file contents so that two quick saves of the same size still count as edits.

```mermaid
flowchart TD
    A["Save a source file"] --> B["Recompile the project"]
    B -->|Success| C["Check affected code"]
    B -->|Error| D["Show the compile error"]
    C --> E["Compare answers with the last run"]
    E --> F["Wait for the next edit"]
    D --> F
```

Restart the watcher after changing `mix.exs`, `mix.lock` or project configuration.
To investigate a particular answer, use `mix sequent --explain Discount.apply_to/2`.
`Sequent.Command` selects the module's claims and reuses current results when it
can. `Sequent.Explanation` describes [what to try next](../guides/when-it-says-unknown.md).

### Reporting a verdict

`Sequent.Answer` carries the claim, verdict and supporting evidence.
`Sequent.Report` formats it for a terminal. `Sequent.Report.JSON` writes
one JSON object per line for `--format json`.

```mermaid
flowchart TD
    A["Collect answers and unreadable modules"] --> B["Apply project policy"]
    B --> C["Print the original verdicts"]
    C --> D["Summarise the run"]
    D --> E["Return the exit code"]
```

For automation, read the final `"claim": "run"` object and check the exit code.
A run that stops during setup may have only this record. An accepted claim
keeps its verdict and includes the reason from `.sequent.exs`.
For a [reviewed check](#checking-a-reviewed-requirement), require exit 0
and `"claims_match": true`.
[CI settings](specs/SQ.09-developer-interface.md#continuous-integration) explain
how stale entries and refutations affect the build.

### Running claims as tests

With `use Sequent.ExUnit, for: Discount` in a test case, each claim appears
as a separate test. You can run just those tests with `mix test --only sequent`.

```mermaid
flowchart TD
    A["List the module's claims"] --> B["Register one test per claim"]
    B --> C["Check the module in setup_all"]
    C --> D["Look up each test's answer"]
    D -->|Failure| E["Show the call and contract line"]
```

`Sequent.ExUnit` shares `Sequent.Current` and its cache with the command.
The tests use project settings and report the same evidence as the terminal.
See the [ExUnit example](../guides/getting-started.md#or-run-it-with-your-tests).

### Preparing a release

Start with the [release criteria](tasks/sequent-tasks.md#release-criteria).
`mix bench` measures the proof stages and writes the [benchmark report](../guides/benchmarks.md).
A docs build uses that report as written. The Livebook tests run the cells in
separate Elixir processes, including the exercise that calls `Sequent.Engine.prove/3`.

```mermaid
flowchart TD
    A["Run mix release.check"] --> B["Inspect the archive and HexDocs"]
    B --> C["Preview with mix release --dry-run"]
    C -->|Stable| D["Check independent results with mix release.review"]
    B --> G["Preview with mix release --dev --dry-run"]
    G --> E
    D --> E["Maintainer confirms a local release"]
    E --> F["Review the version commit and tag"]
```

`Sequent.ReleaseReview` checks the [comparative evidence](specs/SQ.12-benchmarks-and-conformance.md#release-comparison)
before preparing or publishing a stable release. The pilot alone cannot qualify a stable release.
Numbered development packages let readers try Sequent while the comparison is pending.

The Hex package includes the guides, this index, the Livebooks and
`usage-rules.md`. A checkout also supplies the specs and research notes for
the published HexDocs site. The [release guide](../CONTRIBUTING.md#prepare-a-release)
covers the first release, subsequent GitOps updates and publication.
