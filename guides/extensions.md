# Extend Sequent

A verification package can publish a model, a proof tactic or reusable laws.
A model changes what Sequent assumes about a call. A tactic changes the
steps it tries. A law changes what a project asks it to prove. Review those
three changes separately.

## Help with a recursive law

A dial cycles through `:a`, `:b` and `:c`. Suppose a law compares two
implementations of the dial starting at `:a`. After the first tick the
recursive call starts at `:b`, so the original law may tell us too little.

```elixir
defmodule DialSteps do
  @behaviour Sequent.Tactic

  @impl true
  def plan(%{arguments: [:xs]}) do
    [Sequent.Tactic.prefixes([[:tick], [:tick, :tick]])]
  end

  def plan(_), do: []
end
```

Name the tactic on the law. The module can come from another Hex package.

```elixir
law guided(xs :: [:tick | :wait]), tactics: [DialSteps] do
  spin(xs, :a) == count(xs)
end
```

[Run the complete example](../notebooks/custom-tactics.livemd). Sequent
adds the original law to the two proposed cases and checks the empty list.
It must show that adding **either** a tick **or** a pause preserves all
three statements. Leaving `:wait` out of the proposal cannot hide a bug in
that transition.

A tactic can also call `Sequent.Tactic.induct([1, 3], 2)` to take apart the
first and third arguments twice. Sequent checks that recursive instances
fit the original claim and decrease under the same measure.

The law compiler runs `plan/1` as ordinary trusted build code. Keep the
function deterministic. A law accepts at most four modules and four
steps in total. Plans are data once compiled. Search tries them only on
an open law. The JSON field `tactic` identifies the module that supplied a
successful step. A changed plan changes the claims digest.

## Share a model across projects

A package can describe a function with a model when the original
implementation is unavailable to the reader.

```elixir
defmodule GeometryPack do
  use Sequent.Extension,
    models: [{&Geo.steps/1, &GeometryModel.steps/1}]
end
```

Both functions must be public and have the same arity. Install the package
as a dependency in the environment that runs the check. In `.sequent.exs`,
name the compiled module.

```elixir
[extensions: [GeometryPack]]
```

Sequent reads a versioned attribute from the compiled module. Conflicting
bindings stop the check. Sequent tries the real function and the model on
the same inputs when it can run both. A disagreement invalidates answers
that used the model. Agreement on examples leaves those answers conditional
(`proved_if`). Reviewed checks with `--expect-claims` reject model bindings.

To share a family of invariants, export an Elixir macro that emits ordinary
`law` declarations in the caller's module. Use `uses:` there for supporting
laws. Helpers can be `defghost` functions. Such laws are compiled and checked
in the consuming project. Registering a model cannot install an unproved
lemma.

## Keep predictions separate from proofs

Suppose a classifier recommends an action. Require the caller's permission
even for the highest score. Check the policy for all scores, all supported
labels and unavailable replies. Keep inference outside the function under
test.

```elixir
reply = %{label: "go", score: 1000, probabilities: %{"go" => 1000, "wait" => 0}}
{:ok, ^reply} = Sequent.DecisionModel.validate(reply, ["go", "wait"])
```

The adapter chooses the mapping into thousandths. Record that mapping and
how ties and errors are handled. This reply has a valid shape. The request
could still have been labelled incorrectly.

| Host interface | Responsibility | What Sequent consumes |
|---|---|---|
| `Sequent.DecisionModel` | Obtain one prediction, abstention or failure. | A normalized reply for validation. |
| `Sequent.ProofAdvisor` | Rank a fixed list of candidate IDs outside compilation. | A saved permutation. An invalid reply restores the original order. |
| `Sequent.Estimator` | Attach an independent reference label to each final decision. | One row per request in a single series. |

Providers may be listed as `decision_model:`, `proof_advisor:` or `estimator:`
in an extension. `Sequent.Extension.read/1` returns the manifest. The host
decides whether and when to call the modules. Keep credentials and network
requests out of the manifest, tactics and CI.

```elixir
series = %{model: "v3", policy: "threshold-950", dataset: "reviewed-1"}
rows = [
  {"a", series, :deny, :allow},
  {"b", series, :deny, :deny},
  {"c", series, :allow, :lost}
]
{:ok, counts} = Sequent.Estimator.summarize(rows)
{counts.false_approvals, counts.negatives, counts.lost}
# {1, 2, 1}
```

One of two negative examples was approved. The positive request was lost.
Count retries under the same request ID and supply only the final outcome.
A changed model, threshold, retry policy or dataset starts another series.
A sample summary makes no confidence claim and cannot support a proof.
