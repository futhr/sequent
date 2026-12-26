---
name: review
description: Review a change to Sequent for wrong proofs, broken requirements, unsafe engine handling, missing tests and claims that the evidence does not support. Use for a diff, a branch or a requested audit. Gives findings, and repairs only when asked.
---

# Review a change

Input: the diff, the requirements that it names, and its test results. Output: findings with file and line,
an input that shows the problem, and the smallest fix. Say what you ran and what you only read.

Read in this order, because the first kind of defect outweighs all others.

1. **Can something false now be proved?** Look for a new equality, a new "known" value, a dropped
   condition, a pattern that now surely fails, a function added to an allowed list, an answer stored in
   the middle of a cycle, a fact without an origin. Write the false law and run it.
2. **Can an answer depend on luck?** Order of a map, order of claims, number of sessions, time, a seed that
   is not derived from the claim.
3. **Can the engine hurt the run?** A reply without its token, a session used again after a timeout, a
   process that survives, text from user code in a problem.
4. **Does the code do what the spec says?** Compare it with the requirement, not with the commit message.
5. **Do the tests prove the point?** A trap has a twin. A test that passes when the change is removed
   tests nothing.
6. **Do the texts claim more than was shown?** Numbers, "all", "never", and planned things in the present
   tense.

Check that a finding is real before you report it. Keep things that you could not check apart, and say
what is missing to check them. If you found nothing, say what you looked at.

Order findings by harm. Leave out style that the formatter and Credo handle.
