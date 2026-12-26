---
name: skill-editor
description: Change AGENTS.md or a skill in .agents/skills - triggers, scope, overlaps, links and local discovery. Use when guidance is wrong, missing, duplicated or not selected. Not for ordinary code or document changes.
---

# Change the guidance

Input: what went wrong or is missing. Output: a small change in the one place that owns it.

[AGENTS.md](../../../AGENTS.md) holds what is always true. A skill holds the steps for one kind of task. A
spec holds what the software does. Do not repeat one in another. Link to it.

A skill earns its place when it says something specific to Sequent that a careful person would otherwise get
wrong. Advice that fits every project does not belong here. Prefer to shorten a skill over adding one.

The description decides whether a skill is used. It names the task, the mechanism and the moment, and what
the skill is not for. Test it: write down three requests that should select it and two near ones that
should not, and read only the descriptions.

Before you finish, check:

- The folder name equals `name`, and the header parses as YAML.
- Every link resolves from the skill's own folder.
- The table in AGENTS.md lists every skill, once.
- `.claude/` is ignored by Git, and each local link in `.claude/skills` points to
  `../../.agents/skills/<name>`. Leave other entries there alone.
- The text follows [write-docs](../write-docs/SKILL.md).

No build is needed for guidance. Do not add hooks, wrappers or reports.
