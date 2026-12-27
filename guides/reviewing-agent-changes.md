# Reviewing a patch from a coding agent

A print shop accepts signed jobs of up to ten copies while its queue is
running. The owner wants to allow up to twenty copies when an adviser
approves. An approval must never override a pause or a missing signature.

A comparison with the old code would flag the new orders as differences.
Instead, write down exactly which differences the owner agreed to. The
agent can change the implementation while CI checks the same rule on
every attempt.

## Keep the old rule in a separate module

After [installing Sequent](getting-started.md#install), save this as
`lib/print_desk.ex`. The two modules can share a file. The first records
the old rule. The second contains the proposed change and a law.

```elixir
defmodule PrintDesk.Original do
  def accepts?(signed, paused, copies) do
    signed and not paused and copies <= 10
  end
end

defmodule PrintDesk do
  use Sequent, check: :contracts

  def accepts?(signed, paused, copies, advice) do
    limit = if advice == :approve, do: 20, else: 10
    signed and not paused and copies <= limit
  end

  law approved_change(signed :: boolean(), paused :: boolean(),
        copies :: pos_integer(), advice :: :approve | :review | :deny | :unavailable) do
    original = PrintDesk.Original.accepts?(signed, paused, copies)
    extension = signed and not paused and copies in 11..20 and advice == :approve
    accepts?(signed, paused, copies, advice) == (original or extension)
  end
end
```

Equality checks both directions. The shop must still accept a signed job
for ten copies on a running queue when the adviser is unavailable. It must also refuse a job
for eleven in that situation. The proof covers every positive integer,
including counts above twenty.

The application must turn replies and timeouts into the four declared
labels. Sequent checks the Elixir decision for every label. It never asks
a model for advice or estimates how often a reply will be correct.

## Record the requirement

Review the law, input types and `PrintDesk.Original`. In a trusted build,
run the following command and read the last JSON line.

```console
$ mix sequent --fresh --format json --pin-module PrintDesk.Original
```

Keep the non-null `claims_digest` in a CI variable called `REVIEWED_CLAIMS`
outside the patch. A reviewer can approve a requirement before the
implementation passes. A digest identifies what was checked, regardless
of the verdict.

The digest covers the selected claims and the project's compiled contracts,
options, specs and named types. Pinning adds the functions and exports of
`PrintDesk.Original`. Repeat `--pin-module` for any other project modules
that define the reference. Pins don't follow calls into other modules.
Review changes to the build, dependencies and compiler separately.

## Check the candidate

Run this in a trusted checkout. Mix executes project code during compilation
and Sequent tries calls in a second VM. Keep the command and the reviewed
digest under the reviewer's control.

```console
$ mix sequent --fresh --format json --pin-module PrintDesk.Original \
    --expect-claims "$REVIEWED_CLAIMS"
```

Require exit 0 and `"claims_match": true` in the final `"claim": "run"`
record. A missing record or an interrupted process leaves the check unfinished.
These commands require empty `allow`, `accept` and `models` settings.

| Try this edit | What to look for | Exit |
|---|---|---:|
| Keep the code above | The law is proved and the claims match. | 0 |
| Change the approved limit to 21 | A signed job for 21 copies refutes the law. | 1 |
| Change both ten-copy limits to eleven | The law still holds. The pinned reference changed. | 2 |
| Misspell the pinned module name | The run stops with a usage error. | 3 |

For exit 1, use the failing arguments in `example.call` to reproduce the
decision and add a regression test. Keep the law fixed while repairing the
function. For exit 2, inspect `claims_match` and the individual verdicts.
An unresolved or conditional proof also gives exit 2. A change to the
requirement needs a fresh review.

For a smaller example, [check a refund policy in Livebook](../notebooks/agent-decisions.livemd).
The [tool comparison](../docs/research/R.22-verification-for-elixir-agents.md#a-policy-change-an-agent-can-review)
uses the same print shop policy with Sequent, Lynx and Cedar.
