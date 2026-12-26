# Repository instructions

These instructions are for every coding agent and every person who works here. Read
[README.md](README.md), the spec that owns the behaviour in [docs/specs](docs/specs/README.md), and the
current milestone in [docs/tasks/sequent-tasks.md](docs/tasks/sequent-tasks.md) before you change
anything.

## Working agreements

- Never push branches, tags or other Git refs, and never change the visibility of the repository. The
  maintainer does both.
- Preserve work that is not yours, and local client settings.
- Use Conventional Commits. A commit message is one subject line of at most 70 characters, including the
  prefix, without a body or trailers. The reason for a change belongs in the spec, the research note, the
  changelog or a comment, where people look for it.
- Commit under the identity that is configured. Never add an agent, a tool or a bot as author or co-author, and
  add no "generated with" lines.
- Never name, describe or quote another repository that uses or could use this library, and never copy
  code from one. Test
  material is written for the test, or comes from Elixir itself or from third-party packages at a
  fixed commit ([SQ.12](docs/specs/SQ.12-benchmarks-and-conformance.md)).

## Rules of this project

1. A wrong `proved` or a wrong `same` is the worst defect. Stop other work until it has a trap test and a
   fix ([SQ.06](docs/specs/SQ.06-soundness-gates-and-trust.md)).
2. Change the spec before the code. Never describe planned behaviour as if it existed.
3. What is not understood may be anything, or may not return, and the answer names it. Never guess
   ([SQ.03](docs/specs/SQ.03-program-meaning.md)).
4. Purity is an allowed list at every level. What is not on it has effects.
5. A name, atom or string from user code never reaches the engine's text, a command line or a file name
   ([SQ.04](docs/specs/SQ.04-values-types-and-problems.md)).
6. Budgets count steps. A time limit only guards against a stuck engine, and gives `aborted`.
7. cvc5 and Ethos stay separate programs. No NIF, and nothing native to compile
   ([R.12](docs/research/R.12-separate-program-or-inside-the-vm.md)).
8. No runtime dependencies. A new development dependency needs a reason next to it in `mix.exs`.
9. Any change to the evaluator, a gate, a model or a fact runs the soundness sets without random inputs.
10. Do not open the held-out problems to tune the search.
11. Report separately what was read, what was tested, and what the engine answered with a checked proof.

## Skills and discovery

Shared skills live in `.agents/skills/<name>/SKILL.md`. Choose the ones that match a task from their
descriptions, without being asked, and read the whole file before you use it. Keep implicit invocation
enabled.

| Skill | For |
|-------|-----|
| [spec](.agents/skills/spec/SKILL.md) | Defining or changing behaviour before code |
| [implement](.agents/skills/implement/SKILL.md) | Changing the library |
| [soundness-tests](.agents/skills/soundness-tests/SKILL.md) | Traps, twins, edits, the generator |
| [research](.agents/skills/research/SKILL.md) | A question that needs an experiment or a source |
| [review](.agents/skills/review/SKILL.md) | Reading a change for defects |
| [verify](.agents/skills/verify/SKILL.md) | Before a commit, a handoff or a claim that something works |
| [diagnose](.agents/skills/diagnose/SKILL.md) | A failure, or a wrong or surprising answer |
| [write-docs](.agents/skills/write-docs/SKILL.md) | Any text that people will read |
| [benchmark](.agents/skills/benchmark/SKILL.md) | Scores and speed |
| [security-review](.agents/skills/security-review/SKILL.md) | Ports, downloads, running user code, untrusted rules |
| [skill-editor](.agents/skills/skill-editor/SKILL.md) | This file and the skills |

Clients that support it find `.agents/skills` by themselves. Others must read the descriptions there.
Claude Code uses individual symlinks in the ignored folder `.claude/skills`, each pointing to
`../../.agents/skills/<name>`. Keep client settings local, and add no hooks or wrappers.

A request for a review gives findings. Repair only when that was asked too.
