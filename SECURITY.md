# Security

## Reporting a problem

Use "Report a vulnerability" on the Security tab of this repository. Please do not open a public issue
for something that can be used to do harm. Tell us the version, how to repeat it, and what someone
could do with it.

We aim to answer within three days and to say within a week whether we agree. These are aims, not
promises.

A wrong `proved` is a serious defect, and you can report it in a normal issue. Use the private way when
you think that someone could rely on it to get dangerous code accepted.

## Supported versions

Before the first release, fixes go to `main`. After that, we support the latest stable release.

## Extension packages

Treat a package and its compile-time macros as trusted build code. A custom
tactic's `plan/1` runs when the host compiles a law. The checker reads the
resulting steps as data. It never accepts a verdict from the tactic.
`.sequent.exs` can select a compiled extension. Reading its manifest does
not call providers. A user-supplied model remains an assumption even if
every sampled call agrees. Keep provider credentials outside the build.

## What Sequent does on your machine

Sequent is a tool for developers. Run it on code that you would also compile.

- **It runs your code.** Checking a claim calls functions of your project with random arguments. Only
  functions that are on an allowed list, down to the VM's built-in functions, are run. Each call has its
  own process, with a limit on memory and on work. This prevents accidents. It is not a sandbox for
  hostile code.
- **It compiles earlier versions.** `mix sequent --against REV` compiles the code of that revision. As with
  any `mix compile`, its macros and its configuration run. Do not use it on a branch that you do not
  trust.
- **It downloads two programs, once,** when you run `mix sequent.setup`. They come from the official
  releases of cvc5 and Ethos over HTTPS. The expected SHA-256 digests are part of this package. A file
  with another digest is not unpacked. Nothing is downloaded at any other time, and nothing about
  your code is ever sent anywhere.
- **It starts these programs** with an empty environment, in a private folder, and never through a
  shell. What they receive is made of
  generated symbols and numbers. Names and strings from your code are never part of it.
- **It writes** to `_build/sequent`, to your cache folder during setup, and to the files that you name.

If you point `SEQUENT_CVC5` or `SEQUENT_ETHOS` to your own copy, you decide to trust it. A changed solver
cannot cause a wrong `proved`, because its proofs are checked. A changed checker can.

## Rules from users

A later part of Sequent will answer questions about rules that people enter while a program runs
([SQ.14](docs/specs/SQ.14-rules-as-data.md)). Such rules are untrusted. They are limited in size and depth,
and they never become atoms, code, file names or commands. This part does not exist yet.

## What counts as a vulnerability

- A way for the code or data being checked to make Sequent run something outside the allowed list.
- A way to put text into the solver's input, a file name or a command line.
- A download that is accepted although its digest is wrong.
- A process that is still running after the check ended.
- After M6, a rule from a user that stops the program or uses it for something else.
