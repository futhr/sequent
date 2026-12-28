# When the answer is unknown

An `unknown` verdict leaves the claim unresolved. Even hundreds of passing examples can
miss a single failing input.

For a short example, [run the precondition Livebook](../notebooks/empty-range.livemd).
It shows why a claim about an empty set of inputs stays unresolved.

## Ask about one function

```console
$ mix sequent --explain Knapsack.pick/2
```

Look for the case where the proof stopped. What do you know about those arguments that
is missing from the contract? For example, you might know that the list is sorted, while
the typespec allows any order. The case is a clue. A `refuted` verdict requires a real
call that fails.

## Match the message to a next step

| It says | What it means | What helps |
|---------|---------------|------------|
| *Proved as long as no list has more than 4 elements* | The proof only covers lists up to that length. | Try a longer list and [check the recursive helper’s return type](#say-what-a-helper-returns). |
| *The proof may need to know more about* | Sequent lacks information about the listed calls. | Check what each call returns and whether it can raise. |
| *No proof was found, although every part of the code is understood* | Sequent could follow the code but couldn't establish the claim. | [Prove a smaller claim first](#write-the-missing-step-down). |
| *The proof was not found within its limits* | The search ran out of steps. | [Split the question into smaller parts](#make-the-function-smaller). |
| *It may not return, because* | A call might raise or loop forever. | Try to reach the first listed source location with a valid input. |
| *No input can pass the condition* | The typespec and precondition rule out every input. | [Compare the two ranges](../notebooks/empty-range.livemd). Check for a reversed inequality. |
| *No input was found that passes the condition* | Sequent couldn't find a valid input. One may still exist. | Give a valid call as an `@example`. |
| *The function never returns* | There is no result to check. | Check the base case and look for calls that always raise. |
| *if Regex.run/2 returns* | A match can exceed the regular expression engine’s step limit. | [Reduce backtracking](#reduce-backtracking-in-regular-expressions). |
| *Not understood* | Sequent couldn't read an implementation, such as a native function. | [Model the result](#model-a-function-sequent-cannot-read). |
| *It was not run and not proved, because it uses* | The contract calls a function that may have side effects. | Pass the value as an argument. |
| *This part of the result type cannot be checked* | The `@spec` uses an opaque type owned by another module, such as `:queue.queue()`. | Check an observable property through the module’s public API. |
| *The compiled module does not hold its code* | Sequent needs debug information to read the module. | Recompile with `debug_info: true`. |

A line such as *3 calls were stopped* counts trials that exceeded the memory or work
limit. They tell you nothing about the result. If your application really does restrict the
input, a narrower type such as `0..1000` may lead to more useful trials.

An `aborted` check didn't finish. Check the reported cause. If a time guard fired, retry
on an idle machine.

## Say what a helper returns

Sequent reads private functions. A recursive helper may need a typespec that
describes its accumulator and return value. Here the count starts at zero and
each step adds a list length, so the helper can promise a non-negative result.

```elixir
defmodule Tally do
  use Sequent

  @ensures result >= 0
  @spec count_all([[term()]]) :: integer()
  def count_all(lists), do: count_all(lists, 0)

  @spec count_all([[term()]], non_neg_integer()) :: non_neg_integer()
  defp count_all([], count), do: count
  defp count_all([list | rest], count), do: count_all(rest, count + length(list))
end
```

When a proof relies on a helper’s `@spec`, Sequent checks that spec and reports any unresolved assumption.

## Use `Enum` instead of a loop

When a calculation processes each element independently, try a pipeline.
In this example, a sweep can check both the return type and the absence of
exceptions using just the typespec.

```elixir
defmodule Cart do
  @type item :: %{price: non_neg_integer(), count: non_neg_integer()}

  @spec total([item()]) :: non_neg_integer()
  def total(items) do
    items
    |> Enum.reject(&(&1.count == 0))
    |> Enum.map(&(&1.price * &1.count))
    |> Enum.sum()
  end
end
```

Each price and count is non-negative. Their product is non-negative, and so is
the sum. Properties that relate elements to one another, such as sorted order
or uniqueness, may need a law or an `@ensures` on a recursive helper.

## Check the shape of the collection

For a known list of up to four entries, Sequent can follow both the
output and the accumulator through `Enum.map_reduce/3`. The entries
themselves can still be unknown. For example, the difference between
the second reading and the first is always 2 here.

```elixir
law differences(n :: integer()) do
  Enum.map_reduce([n, n + 2], 0, fn value, last ->
    {value - last, value}
  end) == {[n, 2], n + 2}
end
```

With a plain map of two known integer or binary keys, the same claim
must hold in both traversal orders. If the order matters, sort by the
key before computing differences. Sequent can follow `Enum.sort/1` and
`Enum.sort_by/2` on lists of up to two entries. A larger list can
still be checked by the usual library models, which may lose the
relationship between individual entries.

## Model a function Sequent cannot read

Suppose `Tariff.price/1` is written in C. Sequent can read the summation in
`Parcel.total/1`, but it needs to know what a parcel costs.

```elixir
defmodule Parcel do
  @spec total([pos_integer()]) :: non_neg_integer()
  def total([]), do: 0
  def total([grams | rest]), do: Tariff.price(grams) + total(rest)
end
```

The first kilogram costs 450 cents. Each additional kilogram or part of
one costs 120 cents. Write that rule in Elixir.

```elixir
defmodule TariffModel do
  def price(grams) when grams <= 1_000, do: 450
  def price(grams), do: 450 + div(grams - 1, 1_000) * 120
end
```

Register the two functions in `.sequent.exs`.

```elixir
[
  models: [
    {&Tariff.price/1, &TariffModel.price/1}
  ]
]
```

The application still calls `Tariff.price/1`. Run
`mix sequent --sweep --all lib/parcel.ex` to see which proofs depend on the
model. Here’s the part of the report about exceptions.

```text
proved_if  Parcel.total/1 never raises                        lib/parcel.ex:3
  if Tariff.price/1 behaves like its model TariffModel.price/1

Models from .sequent.exs:
  Tariff.price/1 behaves like its model TariffModel.price/1
    They were not compared. Running Tariff.price/1 can do more than give a result.
```

Check the model against the actual tariff on both sides of each price change.
At 1,000 grams it should charge 450 cents. At 1,001 grams it should charge 570.

Sequent can't compare the model with the native function. When both
implementations are pure Elixir and eligible for trials, Sequent runs them
on the same inputs. A disagreement invalidates any proof that used the model.

A partial model can call the original function for cases it leaves open.
Give a recursive model its own `@spec`.

## Reduce backtracking in regular expressions

Consider a pattern that captures the text between leading and trailing spaces.

```elixir
def trimmed(text), do: Regex.run(~r/^\s*(.*?)\s*$/, text)
```

All three parts can match a space. If the rest of the pattern fails, the engine
can spend its step budget trying different ways to divide the spaces. This is
why a proof may depend on `Regex.run/2` returning. If you only need the trimmed
string, use `String.trim/1`.

When you do need a pattern, give each separator a single role. In this example,
a dot ends a domain label. It can never be part of the label itself.

```elixir
defmodule Address do
  use Sequent

  # Each part of the domain ends where the next dot is.
  @spec email?(String.t()) :: boolean()
  def email?(text), do: text =~ ~r/^[^@\s]+@[^@\s.]+(\.[^@\s.]+)+$/

  @spec words(String.t()) :: [String.t()]
  def words(text), do: String.split(text, ~r/\s+/)
end
```

The distinction is the dot in `[^@\s.]`. If you omit it, the same dot could be
part of a label or separate two labels. The typespec checks that `email?/1`
returns a boolean. It says nothing about which addresses are valid.

## Write the missing step down

To show that the order of two days doesn't affect the balance, first show
that appending two ledgers adds their balances. Name that law in `uses:`
so Sequent can use it in the second proof.

```elixir
defmodule Ledger do
  use Sequent

  @type entry :: {:in | :out, non_neg_integer()}

  @spec balance([entry()]) :: integer()
  def balance([]), do: 0
  def balance([{:in, amount} | rest]), do: balance(rest) + amount
  def balance([{:out, amount} | rest]), do: balance(rest) - amount

  law balances_add_up(a :: [entry()], b :: [entry()]) do
    balance(a ++ b) == balance(a) + balance(b)
  end

  law order_of_days_does_not_matter(a :: [entry()], b :: [entry()]), uses: [:balances_add_up] do
    balance(a ++ b) == balance(b ++ a)
  end
end
```

Sequent checks the supporting law first. If the second proof depends on an
unresolved law, look for it in the list of assumptions.

## Make the function smaller

Several independent branches can make one solver question expensive. Extract
a helper where the caller only needs a property of the result. Give the
helper a typespec or a postcondition that captures that property.

## Check one property at a time

If the requirement is to stay within a budget, check that the total never
exceeds the limit. Proving that the selection spends as much as possible
is a separate claim.

## Accept one claim in CI

Suppose your integration tests compare the model with the native tariff.
You decide to accept the conditional proof that `Parcel.total/1` never raises.
In `.sequent.exs` next to `mix.exs`, keep the model mapping and add your reason.

```elixir
[
  models: [{&Tariff.price/1, &TariffModel.price/1}],
  accept: [
    {Parcel, :total, 1, :never_raises, "We check the model against the tariff in integration tests."}
  ]
]
```

```console
$ mix sequent --sweep --strict --all lib/parcel.ex
```

This exits with code 2. Both claims depend on the model, and the entry only
covers `:never_raises`. The return type claim (`:keeps_spec`) still needs a
decision. The other claim names are `:law` and `:ensures`.

Add `--format json` to see the difference. Both records have
`"verdict": "proved_if"`. For `never_raises`, the `accepted` field contains
your reason. For `keeps_spec`, it holds `null`.

When checking modules that use Sequent, `mix sequent` flags entries you can
remove because the claim disappeared or gained an unconditional proof.
You can't accept a refutation.

`mix sequent --allow unknown` allows every `unknown`, including new ones.
Review the report for changes if you use it.

Use `@trusted` only when you can justify an assumption independently. Put the
reason above the function. Any proof that relies on it becomes conditional.
