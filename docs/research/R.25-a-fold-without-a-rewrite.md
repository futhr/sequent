---
sequent:
  id: "R.25"
  topic: "A fold without a rewrite"
  category: research
  status: complete
  created: "2026-12-27"
  updated: "2026-12-27"
  decision: adopted
  tags: ["elixir", "induction", "lynx", "lists"]
---

# R.25 - A fold without a rewrite

Once a container is full, adding another mark should leave it full.
Sequent could prove that rule for a recursive function. It gave up
when the same operation used `Enum.reduce/2`. Does a developer have to
rewrite the fold to check it?

## The two functions

```elixir
defmodule Marks do
  def join(:full, _), do: :full
  def join(_, :full), do: :full
  def join(_, _), do: :empty

  def from_enum(xs), do: Enum.reduce([:full | xs], &join/2)
  def walk([], acc), do: acc
  def walk([x | more], acc), do: walk(more, join(x, acc))

  def valid([]), do: true
  def valid([_ | tail]), do: valid(tail)
  def valid(_), do: false
end
```

Ask whether `walk(xs, :full)` and `from_enum(xs)` each return `:full`
for every proper list. Then change the second clause of `join/2` to return
`:empty`. A single `:empty` in the input now breaks both claims. The
first clause still handles an incoming `:full` correctly.

## Results

| Method | Recursive version | Library version | After the edit |
|---|---|---|---|
| Direct BEAM call with `[:empty]` | `:full` | `:full` | Both returned `:empty` |
| Sequent at `14abadb` | Proved | Unknown at `Enum.reduce/2` | Only the original was run at this revision |
| Sequent with the new equation | Proved | Proved | Refuted both and replayed the examples |
| Lynx 0.4.0 with Lean 4.36.0 | Proved | Proved with two cutoffs | Both proof scripts stopped with open goals |

These are separate claims about the return value. We did not prove
equivalence of the implementations for arbitrary starting values.

In Sequent we used `law walked(xs :: list())` and `law reduced(xs :: list())`
with the two comparisons above. We ran twice with the equation, 400 trials,
one job and a fresh check. Ethos 0.3.0 accepted two certificate checks from
cvc5 1.5.0 per run on the original. The edited versions needed no certificate.
The regression in `test/sequent/eval/reduce_test.exs` also turns sampling
off and tests the order of the reducer arguments with subtraction.

## What Lynx needed

We used `Marks.valid(xs)` as the precondition. A guard such as `is_list(xs)`
also admits a list with an improper tail. The first Lean proof used
induction on `valid/1` and a case split on the next mark.

With the [default translation](https://hexdocs.pm/lynx/0.4.0/Lynx.html)
the library version reached a cycle through the stream implementation
of `Enumerable`. Restricting the protocol to lists uncovered another
cycle in exception formatting. We added two declarations inside the
`laws` block.

```elixir
cutoff Enumerable
cutoff Enum.EmptyError
```

A cutoff raises if reached. A proof of a successful return still has to
show that neither path is taken. In this example the initial list always
has a head and the tail is a proper list. Lean could then check a lemma
for the dispatched function, followed by induction on the compiled fold.
That proof names the compiler's internal fold function. An upgrade can
change the name.

We ran the final scripts twice with `LYNX_CACHE=0`, seed 0 and one case
at a time. Both tools used Elixir 1.20.4 and OTP 29.0.4 on macOS. We
wrote both proofs ourselves. An unfinished proof alone does not establish
a counterexample. Here the direct call independently confirms the edit.

## Decision

Keep a single step for [`Enum.reduce/2`](https://hexdocs.pm/elixir/1.18.4/Enum.html#reduce/2)
in [the library models](../specs/SQ.03-program-meaning.md). Use the head
as the accumulator and reduce the tail. Compare the model with the
installed library, including the calls made before a failure.

The two tools covered the same true claims. In this example Sequent
needed no application-specific proof script. Its maintainers now own
another library equation. That trade is worth measuring on independent
edits before making a broader claim. For a schedule rather than a fold,
the [two-client experiment](R.23-what-a-counterexample-shows.md)
favoured Lynx.
