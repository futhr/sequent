defmodule Mix.Tasks.Sequent do
  @shortdoc "Checks contracts and laws, what an edit changed, or what holds with nothing written"
  @moduledoc """
  Checks the code of a project.

  ## Does it do what is written?

      $ mix sequent

  Checks every module that says `use Sequent`: its laws, what its functions ensure, and for each public function with a
  `@spec` whether it can raise and whether it keeps that `@spec`. Each claim is tried with random arguments first and then
  proved. The answer is one of:

    * `proved` - it holds for every allowed input;
    * `proved_if` - it holds if what is listed holds;
    * `proved_if_returns` - it holds whenever the call returns;
    * `refuted` - with a call for which it really failed;
    * `unknown` - no answer, and what stood in the way. A module that was compiled without its code gets one too;
    * `aborted` - the prover was stopped or failed. This says nothing about the code.

  Options:

    * `--all` - show what is proved too;
    * `--allow proved_if`, `--allow unknown` - do not fail because of such answers. Both can be given.

  ## Did an edit change behaviour?

      $ mix sequent --against main

  Compares each edited function with the last commit that your branch and `main` have in common. Use it to find edits that
  changed something. It cannot approve a change: for many real edits the answer is `open`. For each function it says one of:

    * `same` - both versions return the same for every input, if both end. This is proved;
    * `same_if` - the same, if the functions that are listed behave as assumed;
    * `different` - with a call for which the two versions really gave different answers;
    * `open` - no answer. A person should look at it.

  Options:

    * `--exact` - compare with the named revision itself, not with the last commit in common;
    * `--allow open`, `--allow same_if` - do not fail because of such answers. Both can be given;
    * `--current-packages` - compare although `mix.lock` changed. Both versions then use the packages of today, and a change
      inside a package is not seen.

  The earlier version is compiled below `_build/sequent`. Your files and your index are not touched. Its macros and
  its configuration run, as they do whenever you compile that commit.

  ## What holds with nothing written?

      $ mix sequent --sweep

  Asks two questions about every public function that has a `@spec`: does it never raise, and does it return what
  the `@spec` says? It is a report, not a gate.

    * `--all` - show every answer, not only failures;
    * `--strict` - set the exit code by the answers;
    * `--lost-errors` - also list each `_ ->` that turns an `{:error, reason}` into something else.

  It also lists calls whose caller has no clause for something that can come back: a `case`, or the `else` of a `with`, that
  handles `{:ok, _}` and `:error` while the function also returns `{:error, :late}`. This part looks at every function, with or
  without a `@spec`. It is experimental, and it never changes the exit code.

  ## What about this one?

      $ mix sequent --explain Knapsack.pick/2

  Shows everything about one function, one law or a whole module: what the answer means, all that is missing and not only the
  first lines of it, a case on which the proof is stuck, and what to do next. `Knapsack.pick` and `Knapsack` work too. The exit code is
  0.

  ## While you work

      $ mix sequent --watch

  Stays there, and checks again each time that a source file is saved. The first report is the usual one. After that you see which
  answers are new, good news included, and whatever is still wrong in the file that you saved. `--watch --sweep` does the same
  without anything written. Ctrl+C ends it.

  It compiles in the environment in which `mix` runs, as `mix compile` does. When `mix.exs`, `mix.lock` or a file in `config`
  changes, it ends and asks to be started again. A package that lies in a folder next to the project is not watched.

  ## Options for all of them

    * files, such as `lib/card.ex` - only what these define;
    * `--runs N` - how often each function is run with random arguments, 400 by default;
    * `--jobs N` - how many functions are checked at the same time. It never changes an answer;
    * `--fresh` - use nothing from earlier runs, and keep nothing;
    * `--format json` - one JSON object per line. The last one has `"claim": "run"`, with the exit code, the counts and all versions.
      What Mix and the compiler say goes to standard error.

  Functions are run in a second VM, and only if that can do no harm. One that writes a file, sends a message or calls code
  that may do so is read, but never run.

  ## Earlier runs

  Answers are kept in `_build/sequent/answers`. A module is looked at again when its own code changed, or that of any module
  that it can reach, or a package, or a version of Elixir, Erlang/OTP or Sequent. If the file is deleted, the next run takes
  longer and says the same.

  ## Accepted answers

  `.sequent.exs` in the folder of the project lists what may stay without a proof:

      [
        allow: [:proved_if],
        accept: [
          {Knapsack, :pick, 2, :ensures, "needs a fact about sorted input"}
        ],
        models: [
          {&Tariff.price/1, &TariffModel.price/1}
        ]
      ]

  `allow:` is the same as `--allow` on each run. `accept:` is about one claim each, which is `:law`, `:ensures`,
  `:never_raises` or `:keeps_spec`. `models:` names functions that a proof reads in place of others, such as one that is written in
  C. Both are run on the same arguments if that is safe, and what leans on a model says so. The file is read and never run.

  ## Exit codes

  | Code | `--against` | otherwise |
  |-----:|-------------|-----------|
  | 0 | all are `same`, or allowed | all are `proved`, allowed or accepted |
  | 1 | something is `different` | something is `refuted`, or a model is wrong |
  | 2 | something is `open` or `same_if` | something is not proved, or an entry of `accept:` is not needed |
  | 3 | the check could not be done | the check could not be done |

  A failure of Sequent itself has code 3 as well, and never 1.

  `--sweep` ends with 0 unless `--strict` is given.

  Run `mix sequent.setup` once before the first check.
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
