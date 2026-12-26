---
name: security-review
description: Review the places where Sequent touches something it does not control - engine processes and ports, downloads and digests, running user code, compiling an earlier revision, files it writes, and untrusted rules. Use for a requested audit and when one of these changes.
---

# Review the boundaries

Input: the change or the area. Output: findings with the path from the input to the harm, or the statement
that a path is closed and by what. The promises are in [SECURITY.md](../../../SECURITY.md).

First ask who controls the input. The project's own code is trusted as much as `mix compile` trusts it. The
engine's output, archives before their digest is checked, and rules from users are not trusted.

Follow each path to its end:

- **Engine text:** can a name, atom, string or comment from user code reach it? Try names made of brackets,
  quotes, line ends and engine commands.
- **Processes:** argument list and never a shell, empty environment, empty folder. What happens after a
  crash, a hang, a late reply, `System.halt/1` and `kill -9`? Count the processes afterwards.
- **Downloads:** HTTPS with certificate checks, digest compared before unpacking, no path in the archive that
  leaves the folder, no half-written program left behind.
- **Running code:** only through `Sequent.Runner`, only what `Sequent.Purity` allows, with limits. Look for a
  way to reach an effect through a function value, a protocol or a struct's own module.
- **Earlier revisions:** the revision name goes to Git as an argument that cannot be read as an option.
  Nothing outside `_build/sequent` changes.
- **Files:** a file name from user code, a symlink in the cache folder, a cache entry from someone else.
  Cached data is read without creating atoms or functions.
- **Certificates:** whatever makes the checker say `correct` for something else is a soundness defect. Use
  [soundness-tests](../soundness-tests/SKILL.md).

Show a finding with harmless input. State what you ran and what you read. If a decisive fact could not be
observed, list it as open, without a severity. An audit does not allow you to install programs, use
credentials or publish anything.
