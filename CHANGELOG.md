# Changelog

All notable changes are listed here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/).

A wrong `proved` or a wrong `same` gets an entry under **Soundness**, with the versions it affects
and the kind of claim to check again.

## Unreleased

### Added

- `mix sequent --against REVISION` finds edited functions that behave in another way than before. It compares each with an earlier
  version from Git, and answers `same`, `same_if`, `different` or `open`. It has exit codes for CI, and `--format json`.
- `mix sequent --against` recognises most rewrites of list code, such as `Enum.map/2` and `Enum.sum/1` that became `Enum.sum_by/2`, and looks at the edited
  place alone when the rest of a function is too much for a proof or has effects.
- A claim about lists that stays open is proved for all short lists, and the answer says up to which length. If it fails for one, that list is shown.
- `mix sequent --sweep` asks of every public function with a `@spec` whether it can raise, and whether it
  returns what the `@spec` says.
- The sweep lists calls whose caller has no clause for something that can come back, such as `{:error, :late}`. With `--lost-errors` it also
  lists each `_ ->` that drops the reason of an error. Both are experimental.
- A function that calls itself is proved to return when some measure of its arguments gets smaller: the
  size of a list or a tree, the length of a binary, an integer, or the distance between two.
- `use Sequent` adds contracts and laws to a module: `@requires`, `@ensures`, `@trusted`, `law` and `defghost`. They leave no
  trace in the machine code.
- `mix sequent` checks them, together with "never raises" and "keeps its `@spec`" for each public function. It runs
  every claim on random input first and shows the smallest input that breaks it. What is left is proved, by induction where
  a function calls itself.
- Failures that random input does not hit, such as `a == 2 * b + 4321`, are calculated by the solver and then confirmed by running
  the code. The same is done to tell two versions of a function apart, and to find input for a narrow `@requires`.
- Of the inputs that are tried, a quarter have only small numbers, so that two of them are often equal.
- Missing steps of a proof are looked for: equations that hold in all runs are proved first and then used.
- A law can use other laws of its module: `law sort_sorts(xs :: [integer()]), uses: [:insert_keeps_order], do: ...`.
- Regular expressions in the code are read, with the number and the names of their groups: `[_, year, month] or nil`. Whether they return is
  decided from the expression, because PCRE gives up on some of them, and Elixir 1.20.5 raises an error then.
- `iodata()`, `iolist()` and other lists that may end in something other than `[]` are read in full. A function that forgets such an end is refuted.
- A general `@spec`, such as `[a]`, is also believed and checked for the types with which a function is called.
- Nothing is proved about a function that never returned in any run, and nothing that was refuted is taken for granted in
  another proof.
- Answers are kept between runs. A module about which nothing can have changed is not checked again, and in a module that
  did change, no question is asked twice. The sweep only looks again at functions for which something that they need has
  changed. `mix sequent --fresh` does without all that.
- Idle workers help with functions that need many questions.
- The input with which a claim failed is tried first in the next run, so a repair is tried with the very call that was shown.
- `.sequent.exs` lists claims that a project accepts without a proof, each with a reason. An entry that is not needed any more is
  reported.
- `models:` in `.sequent.exs` names a function that says what another one gives, such as one that is written in C. Proofs then read the
  model, and say that they lean on it. Both are run on the same arguments where that is safe, and a wrong model takes back every answer
  that needs it.
- Protocols of the project are followed: `Shape.area(shape)` is read as a function with one clause for each implementation, and `Shape.t()` means
  every value that has one. For protocols of others, a value that is known to be a certain struct is enough.
- `x in low..high` and `Enum.count/1` are understood for ranges with any bounds, and so are the simple functions of `MapSet`.
- `Enum.max(list, fn -> 0 end)` and its relatives, which say what an empty list gives, are read like the longer forms.
- A call such as `Shop.price(x)` counts as a failure when `price/1` is private. The compiler only warns about it. `--against` finds
  the callers of a function that became private.
- Functions that a native library can replace are never read and never run.
- Code that no VM can stop, such as the comparison of two huge values that share their parts, does not hold up a run. The second VM is
  ended from outside, a new one takes over, and all other answers arrive.
- Results of library functions with default arguments, such as `String.split/2`, and of functions on maps, such as `Map.keys/1`, are
  known by their `@spec`s.
- Sums with a zero and divisions by one follow what the compiler of Erlang makes of them, which is not always what the operator says.
- `@raises SomeError` names the exceptions that a function raises on purpose. "Never raises" is then about all others.
- `@example call(1, 2)` gives an input that is tried first. It helps where neither random input nor the solver finds one that passes `@requires`.
- `Sequent.ExUnit` makes a test of each claim about a module, for projects that check everything with `mix test`.
- `mix sequent --explain NAME` shows everything about one function, law or module: what the answer means, what is missing, a case on
  which the proof is stuck, and what to do next.
- `mix sequent --watch` checks again each time that a source file is saved, and says what is new. It works with `--sweep` too.
- A module that was compiled without its code, for example with `debug_info: false`, is listed as `unknown`. The contracts in it are not
  seen, and nobody would notice otherwise.
- An answer that was not found because the prover ran out of time, failed or gave a wrong proof is `aborted` and says so. It is never kept
  for the next run.
- `--explain` lists the contracts that a proof uses, and each part of a result type that could not be checked.
- With `--format json` the last object says what was asked, the exit code, the counts, and the versions of everything that took part. Standard
  output has nothing but objects, also when a run is aborted.
- `mix sequent.setup` installs the solver cvc5 1.5.0 and the proof checker Ethos 0.3.0, checked by digest, and lets both answer a small question.
