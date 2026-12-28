---
sequent:
  id: "SQ.09"
  title: "Developer interface"
  domain: tooling
  status: implemented
  priority: high
  created: "2026-12-25"
  updated: "2026-12-28"
  tags: ["mix", "messages", "sweep", "ci"]
  depends_on: ["SQ.01", "SQ.05", "SQ.08", "SQ.13"]
---

# SQ.09 - Developer interface

## Overview

Studies of similar tools agree on what drives people away: not knowing whether the code is wrong
or the tool is stuck. This spec defines the command, the messages, the sweep, and the behaviour
in CI.

## Command

```text
mix sequent.setup              install the two pinned programs
mix sequent --against main     which edited functions still behave the same?
mix sequent --sweep            what holds with nothing written?
mix sequent                    check contracts and laws
mix sequent lib/knapsack.ex    only what this file defines
mix sequent --watch            check again after each compile
mix sequent --explain NAME     show everything about one function, law or module
mix sequent --fresh            rebuild the project and skip the answer cache
mix sequent --format json      one JSON object per line
```

| Option | Used with | Meaning |
|--------|-----------|---------|
| `--exact` | `--against` | Compare with the named revision, not with the last commit in common |
| `--current-packages` | `--against` | Compare although `mix.lock` changed, with the packages of today on both sides |
| `--allow open`, `--allow same_if` | `--against` | Do not fail because of such answers |
| `--allow proved_if`, `--allow proved_if_returns`, `--allow unknown` | contracts or strict sweep | Permit the named verdict |
| `--all` | without `--against` | Show every answer, also what is proved |
| `--expect-claims DIGEST` | contracts | Require the reviewed declarations and a proof for every selected claim |
| `--pin-module NAME` | contracts | Include a reference module’s functions and exports in the reviewed digest |
| `--strict` | `--sweep` | Set the exit code by the answers |
| `--lost-errors` | `--sweep` | Also list each `_ ->` that drops the reason of an error |
| `--runs N` | all | How often each function is run |
| `--jobs N` | all | How many functions are checked at the same time. It changes no answer |

`--mutate`, `--receipt` and `--check` follow in M7.

| Exit code | Meaning |
|----------:|---------|
| 0 | `--against`: every edited function is `same`. `--sweep`: always, unless `--strict` is given. Otherwise: every contract, law and automatic check is `proved`, or `proved_if` when allowed, or accepted |
| 1 | Something is `refuted` or `different` |
| 2 | An unresolved or disallowed answer, a stale acceptance or a missing or changed set of expected claims |
| 3 | `aborted` |

The highest code that applies wins, except that 1 always wins.

## Messages

```text
refuted    Shop.Basket.pick/2 keeps its @ensures              shop.ex:9
    Enum.sum(result) <= limit
  is false for
    Shop.Basket.pick([], -1)
      returned []

unknown    Shop.Open.spread/1 never raises                    shop.ex:33
  Not a failure: 400 inputs passed.
  The proof may need to know more about:
    Enum.min_max/2 at shop.ex:34
  It may not return, because
    the left side of `=` does not match at shop.ex:34
    Enum.min_max/2 may raise at shop.ex:34

unknown    Shop.Open.take_all/1 never raises                  shop.ex:48
  A call may break a @requires:
    Shop.Open.take/1 at shop.ex:48
```

These come from a file with one claim for each kind of answer, `test/fixtures/answers/shop.ex`. A test compares what is printed about it, word by
word, and looks for these examples in it.

### Requirements on messages

- **SQ09-R1** The first line says whether the code is wrong (`refuted`) or the tool is stuck
  (`unknown`).
- **SQ09-R2** Messages use names and syntax from the user's source. Internal names never appear.
- **SQ09-R3** The position is that of the contract. For an unknown part or a site it is that of the
  construct.
- **SQ09-R4** A failing input is printed as a call that can be pasted into IEx. A value without a notation of its own, such as a process
  id, is printed as the call that makes it.
- **SQ09-R5** An `unknown` says what stood in the way, and gives a case on which the proof is stuck if the engine has one. `--explain` adds
  what the answer means, everything that is missing, and the next step.
- **SQ09-R6** Unknown parts are counted in the summary, most frequent first. That list says what to model
  next.
- **SQ09-R7** `proved_if_returns` is shown as "holds whenever it returns", with the sites. It is never
  shortened to "proved".
- **SQ09-R8** Functions without any claim are never shown as a problem.
- **SQ09-R9** Results appear as they arrive when a terminal is attached, and in source order otherwise.
- **SQ09-R10** `--format json` writes one object per claim and one per unreadable module. A claim's
  `accepted` field holds the reason from `.sequent.exs` or `null`. Acceptance leaves the verdict unchanged.
  The last object has `"claim": "run"`. It records the question, exit code, verdict counts, environment,
  number of runs and versions of Sequent, Elixir, Erlang/OTP, the engine and the checker.
  If the run aborts, only the run object is printed. Standard output contains JSON alone.
  Mix and compiler messages go to standard error.
- **SQ09-R11** Exit codes are those in the table above.
- **SQ09-R12** In an umbrella project the task runs once, for all applications together, because a claim about one can need the code of
  another. A project inside a larger Git repository works from its own folder.

## The sweep

`mix sequent --sweep` asks what holds with nothing written. For each public function with a
`@spec` it asks whether the function never raises, and whether it keeps its `@spec`.

- **SQ09-R13** The sweep is a report, not a gate. Its exit code is 0 unless `--strict` is given.
- **SQ09-R14** A function that may raise is listed with its sites, and each site is asked about alone.
  Sites that turn out to be unreachable are left out.
- **SQ09-R15** "Never raises" is not asked where raising is the point: names that end in `!`, and functions
  whose `@spec` says `no_return()`. With `@raises` the claim is that nothing else is raised. In all three
  cases, what is raised on purpose does not keep "keeps its `@spec`" from being `proved`. Functions that
  the compiler adds are left out of the sweep.

### The caller handles every answer

A frequent bug is an error that turns into "not found", an empty list or a default. Another is a
caller that crashes on an answer it did not expect. Both can be found with nothing written, also in functions
without a `@spec` and in functions with effects. So the sweep looks at each `case`, and at the `else` of each `with`,
whose value comes from a call.

- **SQ09-R16** An answer without a clause is listed when the code of the callee can produce it, and the engine cannot rule out that it
  comes back at this place. An answer that only the `@spec` mentions is listed apart. Of functions outside of the project only
  the `@spec` is read, and only failures count: `nil`, `:error` and `{:error, _}`. The rest often depends on options.
- **SQ09-R17** A last clause such as `_ -> []` that takes an `{:error, reason}` is listed on request, with `--lost-errors`. It is a
  question for the author, not a defect. A plain `:error` has no reason that could get lost.

First the code alone is read. What a function gives back stands at its end, behind `case` and `with`, or in a function that is
called there. This finds the candidates for a whole project in less than a second, and mostly there are none. Only then is the engine
asked, about each candidate alone.

`{:ok, file} = open(path)` is not listed. In Elixir this says that nothing else is expected, and that the process should fail if it
comes. "Never raises" still names it as a place that can fail.

What is listed is true of the callee. Whether it ever happens is not proved: the caller may be private and only be used in ways that
rule it out. So the list never changes the exit code. It is marked experimental in the output, because so far it was tried
on 46 made-up pairs and on nine public libraries. In the libraries it named four places. Two of them are in a module for
reading HTML, where a call with `"<"` really fails with a `CaseClauseError`. The third is another regular expression that perhaps
always matches. The fourth is right about the callee, but the caller filters its messages before.

## Continuous integration

- **SQ09-R18** A check needs the two pinned programs and no network. A missing one ends with exit
  code 3.
- **SQ09-R19** Checking runs the project's pure code with random arguments. The first page of the guide
  says so.
- **SQ09-R20** Accepted answers are listed in `.sequent.exs`, one claim each, with a reason. The number of
  them is part of every report about one version. Something `refuted` cannot be accepted. An entry that became `proved`,
  or that names something that no longer exists, is reported and gives exit code 2.

```elixir
# .sequent.exs
[
  allow: [:proved_if],
  accept: [
    {Knapsack, :pick, 2, :ensures, "needs a fact about sorted input"}
  ],
  models: [
    {&Tariff.price/1, &TariffModel.price/1}
  ]
]
```

`allow:` takes the same words as the option `--allow`. The claim in an entry is `:law`, `:ensures`,
`:never_raises` or `:keeps_spec`. For `models:` see [SQ.02](SQ.02-contracts-and-capture.md), R18. The report lists them, and says
of each whether it was compared with the real function.

- **SQ09-R21** `.sequent.exs` is data. It is read without evaluating code. Anything else in it is a
  mistake, reported with its line.

## Tests

- **SQ09-R22** `use Sequent.ExUnit, for: Knapsack` turns the claims of a module into ordinary tests, one
  test for each, for projects that prefer `mix test`. Answers are shared with `mix sequent`, and what
  `.sequent.exs` accepts passes. A failing test has the text that the command would print, and points
  to the line of the claim.

Checking contracts while tests run may come after 0.1, as a separate choice for the test
environment.

## Explaining one answer

- **SQ09-R23** `--explain NAME` takes `Shop`, `Shop.total` or `Shop.total/1`. For each claim it shows what the answer means, all that is
  missing or assumed, and one thing to do next. It answers from the last run where nothing changed, and its exit code is 0.
- **SQ09-R24** An open claim shows a case on which the proof is stuck: input for which the engine could not show it, and with
  which the real code did not fail. Without `--explain` it is shown only when all of the code is understood. Otherwise the parts
  that are missing say more.

## Watching

- **SQ09-R25** `--watch` looks at the source folders of every application of the project, compiles after a change, and checks. It goes
  alone or with `--sweep`, and never ends by itself while the project can be checked. Code that does not compile, or a mistake in
  `.sequent.exs`, is reported, and it waits for the next change.
- **SQ09-R26** The first round reports as without `--watch`. A later one shows the answers that differ from the round before, whatever
  they are, and what is refuted in a file that was changed. It counts the others, and the numbers at the end are about all. A line
  number that moved is no difference.
- **SQ09-R27** A change is found by the contents of a file. Two changes within one second are both seen, although Mix compares
  only the time and the size of a file.
- **SQ09-R28** A change of `mix.exs`, `mix.lock` or a file in `config` ends it with exit code 3, because this VM has read them already.

## Livebooks

- **SQ09-R29** Each notebook must run from a fresh Elixir process using the local project.
  A reader can point a copy at a checkout with `SEQUENT_PATH`. An invalid path or a development
  notebook without a checkout must explain how to find the project. A released notebook outside
  a checkout installs its own version from Hex and runs setup. If setup or the pinned engine
  check fails, the exercise must stop before any verdict is shown.
- **SQ09-R30** The README links to each notebook. HexDocs groups the lessons in reading order
  and includes the original Live Markdown. The Hex archive includes the same notebooks.
  Tests must run the cells in order and check the verdicts, including a real counterexample,
  an unresolved claim and a checked proof. Building documentation alone runs no cells.
  The lesson on agent decisions uses fixed labels and makes no model calls. It must show
  how a policy that always refuses can satisfy a one-way contract and fail a two-way one.

## Documentation

- **SQ09-R31** A relative link to a README must reach the same page and heading in HexDocs
  as in the checkout, including the overview, architecture, spec index and research index.
- **SQ09-R32** The Hex archive and HexDocs must include `docs/README.md`. The index links
  each workflow to the modules that implement it and shows its steps from top to bottom.
  HexDocs renders the Mermaid diagrams when the renderer loads. The source must stay
  readable if it cannot load.

## Keeping the reviewed claims

- **SQ09-R33** The final JSON record for a contract check includes `claims_digest`.
  It is null for zero answers. Otherwise it identifies the sorted claim names and
  kinds, including repeats, and the project's compiled contracts, options, specs and
  named types. Use the position-independent rows from SQ.08. Changing an unpinned
  implementation or the number of workers must preserve the digest. Review dependencies
  and compiler changes separately.
- **SQ09-R34** With `--expect-claims DIGEST`, a missing or different digest turns
  exit 0 into 2. Keep refutations, aborts and individual verdicts unchanged. Report
  the mismatch in text or as `claims_match: false` in the JSON summary. A match gives
  true, and no expectation gives null. Require 64 lowercase hexadecimal characters.
  Reject other question modes, watch mode, allowances, accepted claims and model
  substitutions with a usage error. Reject a second expectation even if it matches
  the first. An ordinary check keeps its existing exit codes.
- **SQ09-R35** `--pin-module NAME` includes the named project module, its compiled
  clauses (including private helpers) and its exports in the digest. Match the Elixir
  name exactly, as in `Rules.Original`. A missing or unreadable module is a usage error.
  Repeat the option for each reference module. Order and repetition make no difference.
  File filters select claims, never reference modules. Do not follow calls into other
  modules automatically. With no pins, preserve the original digest format.
- **SQ09-R36** Require either JSON output to record a pin or an expectation to check
  it. Apply R34's mode and settings restrictions to both runs. Dropping a pin or
  changing a pinned function fails the comparison even if the new law is proved.
  Return the same verdicts, mismatch status and exit codes as in R34.

- **SQ09-R37** When a custom step closes a law, name the tactic module in
  the text report and in the JSON claim's `tactic` field. Omit the field for
  ordinary proofs, open claims and refutations.

### Extension packages

- **SQ09-R38** `extensions:` in `.sequent.exs` lists compiled Elixir
  modules. Read the versioned `Sequent.Extension` attribute from each BEAM
  without loading the module. Validate the entire manifest. Reject missing
  or malformed declarations, duplicate packages and competing models for
  one function. Resolve models exactly as for `models:`, including the
  comparison with the real function and the conditional verdict. Include
  model bindings in the reviewed digest when any are configured.
- **SQ09-R39** A package may advertise a decision model, proof advisor or
  estimator. Discovery never invokes these callbacks. Packages can provide
  tactics through SQ02-R25 and law templates through ordinary macros.
  Consumers opt in explicitly to each law, example and tactic. A manifest
  cannot change accepted verdicts or add facts.

## Testing strategy

| Test | Verifies | Where | Covers |
|------|----------|-------|--------|
| SQ09-T1 | Exact output for one claim of each verdict and kind | `answers_test.exs` | R1 R3 R5 R7 |
| SQ09-T2 | No internal name in any message for the reading set | `message_test.exs` | R2 |
| SQ09-T3 | Every printed call is parsed and run, and fails as the message says | `answers_test.exs` | R4 |
| SQ09-T4 | A summary with three unknown parts, and a module without claims | `answer_test.exs` `command_test.exs` | R6 R8 |
| SQ09-T5 | Output with and without a terminal. Every JSON line parses, including accepted claims, model disagreements, missing clauses, removals, run totals and failures | `surroundings_test.exs` `command_test.exs` `report/json_test.exs` | R9 R10 R20 |
| SQ09-T6 | One project for each exit code, and one with several | `command_test.exs` | R11 R13 R18 |
| SQ09-T7 | An umbrella with two applications, where an edit in one matters for the other, and a project in a folder of a larger repository | `surroundings_test.exs` | R12 |
| SQ09-T8 | A function with one reachable and one unreachable site; `fetch!/2`, a `no_return()`, and a struct module | `sweep_test.exs` | R14 R15 |
| SQ09-T9 | Pairs of caller and callee: a missing answer, an impossible one, one that is only promised, and a last clause that hides an error. None is overlooked and none is invented | `unhandled_test.exs` | R16 R17 |
| SQ09-T10 | The guide's first page contains the warning about running code | `guides_test.exs` | R19 |
| SQ09-T11 | A stale entry, an entry with a wrong name, and a file that tries to run code | `settings_test.exs` `command_test.exs` | R20 R21 |
| SQ09-T12 | A module with one false claim gives one failing test | `ex_unit_test.exs` | R22 |
| SQ09-T13 | A function, a law, a module, and a name that does not exist; an open claim shows a case that fits its `@spec` | `command_test.exs` `candidate_test.exs` | R23 R24 |
| SQ09-T14 | One project that is edited while it is watched: a failure, a comment elsewhere, code that does not compile, a repair, and a new `mix.lock` | `watch_command_test.exs` | R25 R26 R28 |
| SQ09-T15 | New, changed, deleted and touched files, and two changes of the same length within one second | `watch_test.exs` | R27 |
| SQ09-T16 | Run the cells in isolated runtimes, including both refund contracts. Check setup with a missing project and inspect the list of packaged and rendered lessons | `livebooks_test.exs` `package_test.exs` | R29 R30 |
| SQ09-T17 | Links with the same basename lead to the right index and preserve their fragments | `test/doc_markdown_test.exs` | R31 |
| SQ09-T18 | Check the packaged index, its vertical diagrams and the HexDocs renderer | `test/doc_markdown_test.exs` `package_test.exs` | R32 |
| SQ09-T19 | Keep the digest across a rewrite and reject changed, weakened, deleted and empty claims, including attempts to allow a verdict | `command_test.exs` | R33 R34 |
| SQ09-T20 | Compare a patch against a pinned policy, change both sides, drop the pin, vary the order and reject missing or unreadable references and ambiguous expectations | `claim_set_test.exs` `command_test.exs` | R34 R35 R36 |
| SQ09-T21 | A checked custom step names the module in text and JSON. Ordinary answers omit it. | `tactic_test.exs` | R37 |
| SQ09-T22 | Resolve extension data without loading a provider, reject invalid models, preserve conditional proofs and invalidate a changed binding. | `extension_test.exs` `command_test.exs` | R38 R39 |

## Sources

- [R.02](../research/R.02-prior-art-in-automatic-induction.md), section "People",
  [R.08](../research/R.08-where-it-helps.md)
