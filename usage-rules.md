# Sequent usage rules

Check each patch against the reviewed Elixir contracts. Keep the requirement
fixed while repairing the implementation. For a function that acts on a
model's advice, include every possible label and the fallback for a timeout.
The proof covers how the function handles those inputs.

Run Sequent only on projects and revisions you trust to compile.
Mix runs macros and configuration. Sequent also runs selected functions with
generated arguments in a second VM.

## Set up the project

- Keep `runtime: false` on the Sequent dependency. Make it available in every
  environment that compiles a module with `use Sequent`. For sweeps and Git
  comparisons alone, `only: [:dev, :test]` is enough.
- Keep BEAM debug information. Sequent reads the compiled definitions from it.
- Run `mix deps.get` and `mix sequent.setup` before the first check. Setup installs
  the pinned cvc5 solver and Ethos proof checker. A missing tool stops the run.

## Choose the check

- Start with `mix sequent --sweep` for existing code. Add a source path to narrow
  the report. Add `--strict` to make typespec findings affect the exit code.
- Use `mix sequent --all` for modules with `use Sequent`. This includes proved
  claims. Use `mix sequent --explain Invoice.due/2` to inspect one function.
- Use `mix sequent --against main` to compare edits with the common ancestor.
  Add `--exact` for the named revision itself. Check changes to `mix.lock`
  before using `--current-packages`, which uses today's dependencies on both sides.
- In an ExUnit case, `use Sequent.ExUnit, for: Invoice` creates one test per claim.
  Run these tests with `mix test --only sequent`.

## Write the property the caller needs

```elixir
defmodule Invoice do
  use Sequent

  @requires credit <= total
  @ensures result + credit == total
  @spec due(non_neg_integer(), non_neg_integer()) :: non_neg_integer()
  def due(total, credit), do: total - credit
end
```

- The input types and `@requires` define the allowed calls. Validate external
  input at runtime. The caller must enforce the credit limit in this example.
- In `@ensures`, use `result` for the return value. Give multi-clause functions a
  common head so the contract can refer to each argument by name.
- Keep conditions pure. They must return `true`. Use a `law` for a relationship
  between calls and `defghost` for helpers used only by the checks.
- Keep the default checks for exceptions and return types unless you explicitly
  want only the written claims with `use Sequent, check: :contracts`.

## Act on the evidence

- For a reviewed set of contracts, use
  `mix sequent --fresh --format json --expect-claims "$REVIEWED_CLAIMS"`.
  Take the digest from the approved run's final `claims_digest` field.
  Never replace the baseline with a digest from the patch under review.
  Check for `claims_match: true`, exit 0 and the expected claims. Review
  dependencies separately. To protect a reference module's functions, use
  `--pin-module Rules.Original` on both runs. Repeat for each helper module
  the reference relies on. Without pins, the digest covers declarations.
- Replay a `refuted` call and keep it as a regression test. Check the caller
  before narrowing a type or adding a precondition to exclude that call.
- Report `proved` with its input range. For `proved_if`, list the assumptions.
  For `proved_if_returns`, explain which calls might fail to return.
- For `unknown`, inspect the reported sites. Passing trials alone prove nothing
  about untried inputs. For `aborted`, fix the run and repeat it.
- Read the scope of `same`. Both versions must finish for the comparison to apply,
  and different exceptions can count as the same failure. Review the assumptions
  on `same_if` and inspect `open` edits manually. A removed public function also
  counts as `different`.
- In CI, read the final `"claim": "run"` record from `--format json` and check
  the exit code. An allowed or accepted verdict keeps its original meaning.
  Record exceptions to project policy in `.sequent.exs` with a reason for each
  accepted claim. A refutation cannot be accepted.

## Extend proof search

- Use `tactics: [MySteps]` on a law. Implement `c:Sequent.Tactic.plan/1`
  with fixed steps. Keep model calls and credentials outside compilation.
- Review a changed plan with the claim. A model supplied through
  `extensions:` has the same trust boundary as a direct `models:` entry.
  A reviewed check cannot use either source of model substitutions.
- Validate model replies before passing them to a policy. Include missing
  replies and abstentions. `Sequent.Estimator.summarize/1` counts observed
  errors and cannot establish a universal property.
