# Research notes

For a tool comparison, start with [Verification for Elixir agents](R.22-verification-for-elixir-agents.md).
[What a counterexample shows](R.23-what-a-counterexample-shows.md) follows one failure
from a function call to a two-client schedule.

Each note answers one question and records a decision. The [specs](../specs/README.md) cite them. A
decision is changed by a new note, not by editing an old one.

| Note | Question | Decision |
|------|----------|----------|
| [R.01](R.01-feasibility-on-real-code.md) | Can Elixir functions be proved automatically, fast and repeatably, without changing them? | Yes, for pure code |
| [R.02](R.02-prior-art-in-automatic-induction.md) | Which proof techniques pay off, and what do users of such tools trip over? | Induction shaped like the recursion, counted budgets, refute first |
| [R.03](R.03-elixir-semantics-and-compiler-hooks.md) | What does Elixir code really mean, and where do we read it from? | Read `:elixir_v1` |
| [R.04](R.04-engine-choice.md) | Which prover does the work, and who checks it? | cvc5, with each proof checked by Ethos |
| [R.05](R.05-llm-assistance-and-statistics.md) | What may a language model do, and what can test runs show? | It proposes, a checker decides. Estimates are never proofs |
| [R.06](R.06-why-a-new-library.md) | Why not Rattle, Lynx, Maude or an existing package? | A new library with a narrow scope |
| [R.07](R.07-attack-on-the-prototype.md) | Is the design sound once its known holes are closed, and what does that cost? | Three strict rules from the first line. They cost no true law |
| [R.08](R.08-where-it-helps.md) | Where would it help real applications, and where not? | A few critical modules each. Value before anything is written |
| [R.09](R.09-open-world-reading.md) | Can it read all code instead of 19%? | Yes. What is unknown may be anything, and is named |
| [R.10](R.10-versions-and-rules.md) | Can it compare two versions, and check rules known only at run time? | Yes. Comparing versions comes first |
| [R.11](R.11-related-work-for-daily-use.md) | What made such tools useful every day? | Fixed questions, and the old version as the specification |
| [R.12](R.12-separate-program-or-inside-the-vm.md) | Should the engine run inside the VM? | No. Separate programs, kept alive |
| [R.13](R.13-induction-on-open-values.md) | Does induction need typed values? | No. One form of value for everything |
| [R.14](R.14-comparing-versions-on-public-history.md) | How often does comparing versions give an answer? | For half of the edits. It stays, and induction comes next |
| [R.15](R.15-facts-found-by-running.md) | Can the prover find a missing step on its own? | Yes. By running the code, and proving what it sees |
| [R.16](R.16-claims-about-ordinary-code.md) | Does it prove claims about money, permissions and maps? | Yes, after six ordinary gaps were closed |
| [R.17](R.17-comparing-versions-held-out.md) | Is comparing versions good enough to approve a refactoring? | No. It finds differences. Our own rule had hidden that |
| [R.18](R.18-arguments-from-the-engine.md) | Can the solver name the failures that random input misses? | Yes, and a run confirms them. In tested code there are few |
| [R.19](R.19-random-claims.md) | Can random code catch the prover? | Once, through the documented types of the library. It also caught the compiler, and code that made us wait forever |
| [R.20](R.20-loops-written-in-another-way.md) | Can two loops be compared that were written in another way? | Yes, in most ordinary cases. Looking for it showed a wrong `same` |
| [R.21](R.21-regular-expressions.md) | What can be said about a regular expression? | That it returns, if the next character always decides which way to go |
| [R.22](R.22-verification-for-elixir-agents.md) | When should an agent use Sequent, Lynx or a policy engine? | Check the actual Elixir policy against a reviewed law. Keep model predictions outside proofs. |
| [R.23](R.23-what-a-counterexample-shows.md) | Can a caller reach the counterexample? | Check the callback separately and replay the order of the calls. Lynx found the order. |
| [R.24](R.24-improper-append.md) | Does a wrong proof count when disabling the optimiser changes the answer? | Yes. Keep potentially improper appends open. |
| [R.25](R.25-a-fold-without-a-rewrite.md) | Does a proof need a hand-written recursive loop? | Both tools proved this fold. Sequent now handles the first step of `Enum.reduce/2`. |
| [R.26](R.26-custom-proof-tactics.md) | How can a tactic strengthen a law safely? | Propose additional starting states and check every transition. |
| [R.27](R.27-when-a-patch-changes-its-test.md) | What if a patch changes its own test? | Both tools proved the edited rule. The protected digest caught the edit. |
| [R.28](R.28-two-directions.md) | What if an estimate can go either way? | Giving each direction 5% exceeded the total allowance. Split it before sampling. |

Every number is marked as measured here, read in a source, or inferred. The code that the prototypes were
tried on is not published, so those numbers cannot be repeated from here. The sets that anyone can rerun are in [SQ.12](../specs/SQ.12-benchmarks-and-conformance.md).
