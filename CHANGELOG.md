# Changelog

All notable changes are listed here. The format follows
[Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow
[Semantic Versioning](https://semver.org/).

A wrong `proved` or a wrong `same` gets an entry under **Soundness**, with the versions it affects
and the kind of claim to check again.

## Unreleased

### Added

- `mix sequent --against REVISION` compares each edited function with an earlier version from Git, and answers
  `same`, `same_if`, `different` or `open`. It has exit codes for CI, and `--format json`.
- `mix sequent --sweep` asks of every public function with a `@spec` whether it can raise, and whether it
  returns what the `@spec` says.
- A function that calls itself is proved to return when some measure of its arguments gets smaller: the
  size of a list or a tree, the length of a binary, an integer, or the distance between two.
- `mix sequent.setup` installs the solver cvc5 1.5.0 and the proof checker Ethos 0.3.0, checked by digest.
