---
name: diagnose
description: Find the cause of a failing test, a crash, a wrong or surprising verdict, a claim that stays unknown, a slow question, or an answer that changes between runs. Use when the cause is not known yet.
---

# Find the cause

Input: the claim or command, what it answered, and what was expected. Output: the cause, a small case that
shows it, and a fix in the module that owns it when that was asked.

A wrong `proved` or `same` comes first. Stop other work and use
[soundness-tests](../soundness-tests/SKILL.md).

Reduce before you explain. Delete clauses, arguments and helpers while the answer stays the same. Then
look at the stages one by one, and find the first that is wrong:

1. **Reader:** is this the code that you think it is? Macros, default arguments and `use` add functions.
2. **Evaluator:** run the model and the VM on the same input. If they differ, stop here.
3. **Unknown parts:** read the list in the answer. Most `unknown` answers are explained there, and the cure
   is a model, a primitive or a tighter `@spec`.
4. **Problem:** is a fact missing from the text? Ask again with everything included. If it closes now, the
   selection dropped too much.
5. **Engine:** give the same file to cvc5 by hand, with a larger budget. If it closes, it is a question of
   budget or of stated shapes. If it finds an example, run that on the VM.
6. **Certificate:** read what Ethos printed.

If the answer changes between runs, compare the text of the two problems. Different text means that
an order or a number is not fixed. Equal text and different answers mean that a session kept something,
or that the time guard fired where the counted budget should have.

If a question is slow, look at the size of the text first, and at the number of open branches second. The
usual cause is something known that was forgotten on the way.

Test the explanation: it must predict what happens when you change one thing. Do not raise a budget, add a
retry or catch an error to make a symptom go away. Keep the small case as a test.
