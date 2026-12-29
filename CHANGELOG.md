# Changelog

All notable changes are listed here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/).

A wrong `proved` or a wrong `same` gets an entry under **Soundness**, with the versions it affects
and the kind of claim to check again.

<!-- changelog -->

## Unreleased

## [v0.1.0-dev.1](https://github.com/futhr/sequent/tree/v0.1.0-dev.1) (2026-12-29)

### Added

- Try a stronger induction hypothesis for laws about lists of literal
  atoms or integers. A law can request additional steps from a custom
  `Sequent.Tactic`. The report names a tactic that closes the proof.
- Preserve symbolic entries in short collections through mapping, sorting,
  taking a prefix or suffix, and building a map or set. Follow both outputs
  of `Enum.map_reduce/3` on up to four list entries and both orders of
  a two-entry plain map with known integer or binary keys. Compare
  two-element lists with `Enum.sort/1`, including pairs and triples.
- Read model bindings from `Sequent.Extension` manifests. The JSON digest
  now includes configured bindings. Reviewed checks still reject them.
- Validate predictions, replay offline rankings and count errors on labelled
  samples without contacting a model provider.

### Soundness

- In `0.1.0-dev`, Sequent could prove an equality involving an improper
  append that the optimised BEAM evaluated as false. Recheck claims
  involving `++` or `:lists.append/2` with `--fresh`. When the tail may be
  improper, the result can now stay open. The generated checks also count
  failures that disappear when compiler optimisation is disabled.
- In `0.1.0-dev`, Mix could reuse old bytecode after a same-size edit with
  the same timestamp. A check could then report `proved` or `same` for the
  previous code. Rerun affected checks with `--fresh`. It now recompiles
  the project, even after another Mix task compiled it in the same VM.
- In `0.1.0-dev`, Sequent could prove any claim about code that reaches
  a private function of the standard library with literal arguments, such as
  `List.insert_at([x], 1, "a")`. It ran the private function by name and took
  the VM's refusal for an error of the call. Recheck claims about code that
  calls the standard library with `--fresh`.
- In `0.1.0-dev`, `List.keyfind/4`, `List.keymember?/3` and their `:lists`
  forms were read as returning for an empty list and a position that the VM
  refuses. Recheck claims with `--fresh` unless the position is a small
  positive literal.
- In `0.1.0-dev`, `:maps.take/2` was read as always raising for a tuple as key.
  This also affects `Map.pop/3`, `Map.pop!/2` and `Map.pop_lazy/3`. Recheck
  claims about them with `--fresh`.
- In `0.1.0-dev`, `Enum.map/2`, `Enum.each/2`, `Enum.reduce/2`, `Enum.reduce/3`
  and the functions of `:lists` that take a function were read as returning when
  they got something that cannot be called and had nothing to call it on.
  `:lists.filter/2`, `:lists.any/2` and `:lists.all/2` also accepted a test that
  gives neither `true` nor `false`. Recheck claims where the function is
  an argument, or where Erlang gets such a test, with `--fresh`.

### Fixed

- A second `--expect-claims` now stops the run instead of replacing the
  reviewer's digest.
- A production build from the Hex archive no longer fails while looking for documentation
  sources that only exist in the checkout.
- Links to the overview, spec index and research index open the correct page in HexDocs.
- The CI documentation build excludes test fixtures and their broken anchors.
- `mix sequent --against REVISION` could list functions as edited that nobody
  edited, when a macro makes their clauses from a map. An earlier revision now
  compiles to the same code each time. The working tree is still compiled by
  Mix, so a function of this kind can appear there.

### Changed

- `Sequent.Eval.ConstantFolding` handles calls with literal arguments.
  `Sequent.Report.JSON` formats machine-readable output. The existing report
  functions still accept the same arguments.
- Solver questions reuse the symbol lists of definitions and facts. The final question
  retains the original declaration order.
- The internal modules `Sequent.Kept`, `Sequent.Earlier`, `Sequent.Spare` and
  `Sequent.Against.Late` moved to `Sequent.Cache`, `Sequent.Cache.Counterexamples`,
  `Sequent.Peer.Standby` and `Sequent.Against.IndirectCalls`, respectively.
- HexDocs groups modules by task. Specs and research notes show their status and date
  under the title.

### Added

- A [comparison with Lynx and Cedar](docs/research/R.22-verification-for-elixir-agents.md)
  works through the same policy edits in all three tools.
- `mix release --dev` prepares a numbered development package for evaluation.
  `mix release.review` checks the independent comparison before a stable
  release can be tagged or published.
- The [architecture index](docs/README.md) traces each check through the code.
  The Hex package includes the index and [usage rules](usage-rules.md).
- `mix release --dry-run` previews a local version commit and tag. Released
  Livebooks can install the matching Hex package outside a checkout.
- The [Livebooks](README.md#try-it-in-livebook) cover typespecs, contracts, laws,
  empty input ranges and proof checking. The refund lesson checks a policy for
  every possible recommendation from an agent.
- `mix bench` measures proof stages, allocations and cached and uncached sweeps.
  It writes the [benchmark report](guides/benchmarks.md) for HexDocs.

#### Checking a project

- `--expect-claims` fails a contract check if the reviewed declarations or
  selected claims change. The final JSON record includes their digest.
- `--pin-module` includes the functions and exports of a reference module in
  that digest. The [agent review guide](guides/reviewing-agent-changes.md)
  shows how to catch an edit to both a policy and its implementation.
- `mix sequent.setup` installs cvc5 1.5.0 and Ethos 0.3.0, verifies their digests
  and tests them on a small proof.
- `mix sequent --sweep` checks public functions with typespecs for unexpected
  exceptions and return values outside the declared type.
- The sweep flags missing clauses, such as a caller that overlooks `{:error, :late}`.
  Add `--lost-errors` to find catch-all clauses that discard error details.
  Both checks are experimental.
- `mix sequent --against REVISION` compares edited functions with an earlier Git
  revision. It reports `same`, `same_if`, `different` or `open`, and identifies
  callers of functions that became private.
- The comparison recognizes some equivalent list operations, including a map
  followed by a sum rewritten with `Enum.sum_by/2`. It can also examine the
  edited expression in isolation. For a proof limited to short lists, the
  report gives the maximum length covered.
- `mix sequent --watch` reports changes after each compile. It also works with
  `--sweep`. Idle workers can help with expensive functions.
- Sequent reuses answers when the code they depend on is unchanged. The sweep
  tracks dependencies down to individual functions. A previous counterexample
  is tried again if it still fits the input conditions. Use `--fresh` to bypass
  the cache.

#### Contracts and proofs

- `use Sequent` supports `@requires`, `@ensures`, `@trusted`, `law` and `defghost`.
  These declarations leave the executable code unchanged.
- `@raises` lists expected exceptions. `@example` supplies an input to try
  before random trials, which helps with narrow preconditions.
- `mix sequent` checks contracts, laws, exceptions and return types.
  `Sequent.ExUnit` turns each claim into an ExUnit test.
- Random trials favor small numbers in a quarter of the inputs. Sequent
  shrinks failures and can ask the solver for inputs that trials missed.
  It confirms a proposed counterexample on the VM before reporting it.
- A recursive proof can use a decreasing measure, such as the length of a list,
  the size of a tree or the distance between two integers. Sequent also tries
  to prove equations suggested by sample runs. A law can name supporting
  laws in the same module with `uses:`.
- Sequent checks that a claim has valid inputs and that the function can
  return. Refuted assumptions cannot support another proof.
- `models:` in `.sequent.exs` associates a function with an Elixir model.
  Proofs list this assumption. When both functions can run in trials, a
  disagreement invalidates answers that depended on the model.

#### Reading Elixir

- Sequent can now use the first element of a nonempty list as the
  accumulator when proving a claim about `Enum.reduce/2`.

- The reader supports improper lists, including `iodata()` and `iolist()`.
  It specializes generic typespecs to the argument types at the call site.
- For project protocols, Sequent considers the implementations available in
  the project. It can also follow external protocols for known structs.
- Models cover range membership and counting, common `MapSet` functions and
  the empty-input callbacks of functions such as `Enum.max/2`.
- The evaluator uses library typespecs for functions with default arguments
  and for map operations. It accounts for compiler rewrites of addition by
  zero and division by one. A remote call to a private function counts as a failure.
- Sequent reads regular expression capture groups and checks for patterns
  that may exceed the matching limit. It skips functions that a native
  library can replace.
- If a trial stalls in an operation the VM cannot interrupt, Sequent can
  replace the worker VM and continue the other checks.

#### Reports and CI

- `--explain NAME` shows the assumptions behind one answer, unresolved parts of
  a return type and, when available, an input where the proof stopped.
- `.sequent.exs` accepts individual unresolved claims with a reason. The check
  flags entries that no longer apply.
- Modules compiled without debug information appear as `unknown`. Sequent
  cannot see any contracts in those modules.
- A stuck solver, a failed process or a rejected proof results in `aborted`.
  Sequent discards that answer.
- `--format json` reserves standard output for one JSON object per line. The
  final object summarizes the run, including exit status and tool versions.
