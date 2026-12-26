---
sequent:
  id: "R.11"
  topic: "Related work for daily use"
  category: research
  status: complete
  created: "2026-12-26"
  updated: "2026-12-26"
  decision: adopted
  tags: ["prior-art", "rules", "equivalence", "models"]
---

# R.11 - Related work for daily use

## Summary

[R.02](R.02-prior-art-in-automatic-induction.md) looked at how provers find proofs. This note looks at
what made such tools useful every day. Three things stand out: fixed questions instead of written
specifications, the old version as the specification, and a run of the real code before anything is
called wrong. Everything here was read in its source, unless marked "abstract only".

## Questions instead of specifications

- **Zelkova** (AWS) compares two access policies. The user writes no specification. Of a
  million random questions, 99% were answered in under 160 ms
  ([paper](https://cs.utexas.edu/~hunt/FMCAD/FMCAD18/papers/paper3.pdf)). Users later get
  three fixed questions, such as "no new access"
  ([docs](https://docs.aws.amazon.com/IAM/latest/UserGuide/access-analyzer-custom-policy-checks.html)).
- **Cedar** answers five questions on one shared compiler in tens of milliseconds
  ([paper](https://cdn.amazon.science/9f/c9/5d18658a41c48628b686493aa327/scipub-approval152134-46496997-symcert-verifying-smtbased-policy-analyses.pdf)).
- **CEL's verifier** (Google) treats a function without a model as unknown, and replays the
  solver's input on the real runtime. Confirmed is "violated", otherwise "inconclusive"
  ([source](https://github.com/google/cel-java/tree/main/verifier)). SQ.01 uses the same rule.

All of them own the rule language. Sequent cannot, because each application has its own.

- **Serval** shows the way out: write an ordinary interpreter and run it on a fixed program with
  an open input. The interpreter becomes the verifier
  ([paper](https://unsat.cs.washington.edu/papers/nelson-serval.pdf)). Its main cost was too many
  branches.
- A second, hand-written model beside the real engine drifts. One team had to add each feature
  in three places
  ([note](https://nvidia.github.io/OpenShell-Research/dev-notes/posts/2026-11-09-cedar-policy-language.md)).

Taken over: a few fixed questions, the application's own interpreter, a check when rules
change and never during a request ([SQ.14](../specs/SQ.14-rules-as-data.md)).

## The old version is the specification

- Refactorings by six language models changed behaviour in 19 to 35% of cases. The existing
  tests missed about 21% of those ([paper](https://arxiv.org/pdf/2602.15761)).
- **ARDiff** keeps unchanged code closed and opens it only when needed. It solved 63 of 73 equal
  pairs ([paper](https://people.ece.ubc.ca/~mjulia/publications/ARDiff_2020.pdf)).
- On pairs of C programs without contracts, another tool decided 70 of 272. It never said "equal"
  wrongly ([paper](https://arxiv.org/pdf/2607.10291)). Many answers will stay open.
- **Alive2** needs no annotations and found 47 new compiler bugs
  ([paper](https://users.cs.utah.edu/~regehr/alive2-pldi21.pdf)).

Taken over: closed callees first, no annotations, and an honest "open"
([SQ.13](../specs/SQ.13-same-behaviour.md)).

## Models that users add

- Experts get axioms wrong. Dafny's sequence axioms contradicted each other for over a year, and
  the same happened in other tools ([paper](https://arxiv.org/pdf/2105.04385)). Asking the
  solver to prove `false` can miss it.
- Dafny lists every assumption and can fail when the list differs from a committed file
  ([manual](https://dafny.org/dafny/DafnyRef/DafnyRef)).

Taken over: a user's model is ordinary Elixir that can be run, so it can be wrong but not
contradictory, and is compared with the real function on random inputs. The list of
assumptions is a file in the repository.

## Money

- A theft of over $100 million used rounding in the wrong direction. The property "nothing is
  lost" had been proved, and held. "A round trip never gains" was missing
  ([post](https://www.certora.com/blog/breaking-down-the-balancer-hack)).
- `Decimal` reads its precision from the process dictionary
  ([docs](https://hexdocs.pm/decimal/Decimal.Context.html)), so its functions are not pure.

Taken over: later, a pack of ready claims for money, because the missing claim was the
problem and not the proof.

## Contracts written by a language model

- In one pipeline 99.1% of results were accepted by the verifier, and 94.7% of those had no
  promise at all ([abstract only](https://arxiv.org/pdf/2611.05590)).
- Promises written from the *text description* caught 64 real bugs
  ([paper](https://arxiv.org/pdf/2310.01831)).

Taken over: a model may suggest a contract from the documentation. A person accepts it, and
sees how many small code changes the contract would catch.

## Not taken over

A new rule language, automatic acceptance of guessed contracts, a solver inside a live
request, and format descriptions for binary protocols.
