defmodule Mix.Tasks.Sequent do
  @shortdoc "Checks contracts, typespecs and changes in behaviour"
  @moduledoc """
  Checks contracts, inspects public functions or compares two revisions.

  Run `mix sequent.setup` once before the first check. Use only projects and revisions
  you trust to compile. Sequent runs selected pure functions in a second VM.

  ## Check contracts and laws

      $ mix sequent --all

  Checks modules that call `use Sequent`. By default this includes public functions
  with a `@spec`. See `Sequent` for the contract syntax and `Sequent.Answer` for the verdicts.

    * `--all` includes proved claims.
    * `--expect-claims DIGEST` checks that the reviewed declarations and selected
      claims still match. Take `claims_digest` from the last JSON record of a
      trusted run. Pin it outside the patch. A change or an empty run fails the
      check. Give the option once. Use it without allowances, accepted claims
      or models. See `Sequent.ClaimSet`.
    * `--pin-module Rules.Original` adds a project module's functions and exports
      to the digest. Repeat it for each reference module on both the initial
      JSON run and the check with `--expect-claims`. Both runs recompile the
      project and require the same restrictions on settings.
    * `--allow proved_if`, `--allow proved_if_returns` and `--allow unknown` let the
      specified verdicts pass. Repeat `--allow` for each one.

  ## Compare revisions

      $ mix sequent --against main

  Compares edited functions with the last common ancestor of your branch and `main`.
  Building the old revision under `_build/sequent` runs its macros and configuration.

    * `--exact` uses the named revision itself.
    * `--current-packages` uses the current dependencies for both versions even if
      `mix.lock` changed. This hides changes inside dependencies.
    * `--allow open` and `--allow same_if` permit unresolved and conditional comparisons.

  A `same` result covers return values and external calls when both versions finish.
  It doesn't distinguish two failures or establish termination. Read the assumptions
  on `same_if` and review `open` functions manually. A `different` result shows the call
  that changed or names a public function that disappeared.

  ## Check existing typespecs

      $ mix sequent --sweep lib/cart.ex

  Checks public functions with a `@spec` for unexpected exceptions and return type
  errors. Use `--all` to see every answer and `--strict` to set the exit code from them.

  The sweep also looks for missing clauses in `case` and `with … else` expressions,
  including in functions without a typespec. Add `--lost-errors` to find catch-all
  clauses that discard an error reason. These experimental findings don't affect the exit code.

  ## Investigate a claim

      $ mix sequent --explain Knapsack.pick/2

  Prints the full report for a function or law, including a case where the proof stopped
  when one is available. You can also give a name without its arity or a whole module.

  ## Watch a project

      $ mix sequent --watch

  Checks again when you save a file. After the first run, the report focuses on changed
  answers and remaining problems in the saved file. Combine with `--sweep` to check typespecs.

  Restart the watcher after changing `mix.exs`, `mix.lock` or configuration. It doesn't
  watch dependencies outside the project. Press Ctrl+C to stop.

  ## Shared options

    * Pass file paths to restrict the check to modules defined in those files.
    * `--runs N` sets the number of random trials per function. The default is 400.
    * `--jobs N` limits the number of concurrent workers.
    * `--fresh` recompiles the current project, ignores the cache in
      `_build/sequent/answers` and saves no answers.
    * `--format json` writes one JSON object per line. The last has `"claim": "run"`,
      counts, versions and an exit code. Mix and compiler messages go to standard error.
      This option is unavailable in watch mode.

  ## Project settings

  Place `.sequent.exs` next to `mix.exs`. Sequent reads the file as data.

      [
        allow: [:proved_if],
        accept: [
          {Knapsack, :pick, 2, :ensures, "needs a fact about sorted input"}
        ],
        models: [
          {&Tariff.price/1, &TariffModel.price/1}
        ]
      ]

  `allow:` applies to a whole verdict. `accept:` names one claim and gives a reason.
  Its kind is `:law`, `:ensures`, `:never_raises` or `:keeps_spec`. Stale entries fail the check.
  `models:` pairs functions with their models. A proof that relies on a model says so.
  See `Sequent.Settings` for details.

  ## Exit codes

  | Code | Comparison | Contract check |
  |-----:|------------|----------------|
  | 0 | All edits agree or are allowed | All claims are proved, allowed or accepted |
  | 1 | A difference | A refutation or an incorrect model |
  | 2 | An unresolved or conditional comparison | An unresolved claim, stale acceptance or changed claim set |
  | 3 | The check failed to complete | The check failed to complete |

  A difference or refutation takes precedence over other verdicts. A sweep reports
  findings without failing the build unless you pass `--strict`.
  """

  use Mix.Task

  alias Sequent.Command

  @impl Mix.Task
  @spec run([String.t()]) :: :ok
  def run(arguments) do
    case Command.run(arguments, &IO.write/1, &IO.write(:stderr, &1)) do
      0 -> :ok
      code -> exit({:shutdown, code})
    end
  end
end
