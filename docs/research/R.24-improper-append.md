---
sequent:
  id: "R.24"
  topic: "What counts as a wrong proof"
  category: research
  status: complete
  created: "2026-12-27"
  updated: "2026-12-27"
  decision: adopted
  tags: ["elixir", "compiler", "soundness"]
---

# R.24 - What counts as a wrong proof

A claim proved by Sequent at `942207d` failed on the running VM. The
generator printed zero wrong proofs. It had classified the failure as a
compiler difference and left it out of the total.

This changes the decision in [R.19](R.19-random-claims.md). A single
counterexample on the running VM defeats a proof about that code. Turning
off optimisations can help explain the failure. It cannot excuse it.

## Reproduction

The first run generated 17,910 claims. Seed `1798379535112`, `law_9`,
failed for the arguments `{}` and `0`. We reduced the example to this
function.

```elixir
defmodule Append do
  def equal?(x) when is_tuple(x) do
    [nil | x] === (List.insert_at([], 0, nil) ++ x)
  end
end

Append.equal?({})
```

Constructing the two lists by hand gives the same cell with an empty
tuple for its tail. The compiled function returned `false` on OTP
27.3.4.18, 29.0.4 and 29.1.2. The type guard matters. In a separate
experiment with the prefix passed as an argument, removing the guard
changed the result for the same values.

To replay the original claim, run

```console
MIX_ENV=test mix run bench/generated.exs --seeds 1798379535112-1798379535112 --show
```

The regression in `test/sequent/eval/append_test.exs` also checks the
verdict directly. A successful generator run alone would not distinguish
an open claim from a claim that was never generated.

## How much information should we give up?

When a nonempty prefix may be appended to an improper tail, the evaluator
leaves the result open on that path. An empty prefix and a proper suffix
remain useful cases. The left operand can still raise.

The first fix lost a proof that filtering distributes over append. The
filter returned an empty list, a recursive call, or a cell whose tail
came from a recursive call. In a finite evaluation, all three choices
end in a proper list. One arm returning an arbitrary value would invalidate
that argument. We check all arms and make no assumption about termination.
See [SQ03-R49](../specs/SQ.03-program-meaning.md).

The generator counts disagreements even when the optimiser changes the
outcome. This also applies to the loop checks. The separate `min` and `max`
observation in R.19 remains unexplained. This experiment supplies no
general guarantee about compiler optimisations.

## Cost of the change

On Elixir 1.20.4 and OTP 29.0.4 we replayed seeds 1798379535000 through
1798379535599. Both runs generated 17,910 claims and found a counterexample
to 9,667 of them. The original run reported 7,355 proved, including the
wrong proof. With the new rule 7,328 were proved and none of those had a
counterexample in the run. The evaluator knew the full result on 209,845
of 214,920 calls, down from 209,877. These are counts on the development
set that exposed the defect. They do not measure other programs.
