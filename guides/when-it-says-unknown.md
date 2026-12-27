# When the answer is unknown

`unknown` says something about Sequent, not about your code. It tried and could not decide. Here is what you can do, starting with what helps
most often.

## Ask about one function

```console
$ mix sequent --explain Knapsack.pick/2
```

shows everything about it: all that is missing, not only the first three lines of it, a case on which the proof is stuck, and what to do next. The
case is input for which Sequent could not show the claim. It has run your code with it, and nothing went wrong, so look at it with the question "how
do I know that this is right?". The answer is often the missing step.

## Read what it says first

The first line tells you how many inputs passed. If some hundreds did, the claim is probably true, and what is missing is a proof.

The next lines name what stood in the way:

| It says | What it means | What helps |
|---------|---------------|------------|
| *Proved as long as no list has more than 4 elements* | The claim holds for every short list. The proof for longer ones was not found | Often enough. For more, [say what the loop returns](#say-what-a-helper-returns) |
| *The proof may need to know more about:* a list | A call that may return anything or raise, or a loop | Handle the result of the call with a last clause, or move it out of the function. For a loop, [say what it returns](#say-what-a-helper-returns) |
| *No proof was found, although every part of the code is understood* | A step is missing | [Write the step down](#write-the-missing-step-down) |
| *The proof was not found within its limits* | The question is too large | [Make the function smaller](#make-the-function-smaller) |
| *It may not return, because* a list of places | Something there can raise, or run forever | Look at the first place. It may be a real mistake |
| *No input can pass the condition*, or *No input was found* | `@requires` asks for too much | Look at the condition |
| *The function never returns* | It raised or ran on for every input | A promise about its result says nothing. Look at the function |
| *if Regex.run/2 returns*, or another function that takes a regular expression | The expression can need too many steps for some text | [Give the expression one way](#give-a-regular-expression-one-way-through-the-text) |
| *Not understood:* a function that is written in C or Rust, or one of a package | There is no code that Sequent can follow | [Say what it gives](#say-what-a-function-gives-that-cannot-be-read) |
| *It was not run and not proved, because it uses* a call | A contract may only read values | Pass the value in as an argument |
| *This part of the result type cannot be checked* | The `@spec` promises a type that another module keeps to itself, such as `:queue.queue()` | Return something with a type that can be read, or accept the claim |
| *The compiled module does not hold its code* | It was compiled without debug information, so there is nothing to read | Compile it with `debug_info: true` |

One line is easy to misread. *3 calls were stopped* means that they took more than a million steps or too much memory. That is not a failure. Often
the random numbers were just very large. A smaller type in the `@spec`, such as `0..1000`, gives more useful runs.

`aborted` is something else: the prover was stopped by the clock, or it failed. This says nothing about your code, and it is not kept. Run
`mix sequent` again when the machine has less to do. If the same claim is aborted twice, please report it.

## Say what a helper returns

Sequent reads your private functions too. But a loop is more than it can see at a glance, and a `@spec` tells it what comes out.
Give a `@spec` to every helper that calls itself:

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

A `@spec` is never believed blindly. If the answer leans on it, it is checked, and if that fails the answer says so.

## Use `Enum` instead of a loop

Often no helper is needed. Sequent knows what the functions of `Enum` do with each element, so a pipeline is usually easier for it
than a loop of your own. Nothing has to be added here:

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

Both claims are proved: it never raises, and the total is never negative. It works because each step can be explained with a single
element. A price times a count is not negative, and a sum of such numbers is not either.

What only holds for the whole list is another matter. That the list is sorted, that its elements are all different, or that a
total equals the sum of two other totals needs a law, or a loop with an `@ensures`.

## Say what a function gives that cannot be read

Here the price comes from a function that is written in C:

```text
defmodule Parcel do
  @spec total([pos_integer()]) :: non_neg_integer()
  def total([]), do: 0
  def total([grams | rest]), do: Tariff.price(grams) + total(rest)
end
```

Is a total ever negative? Nobody can tell from this code. But you know what `Tariff.price/1` does, so write it down as an ordinary function:

```text
defmodule TariffModel do
  def price(grams) when grams <= 1000, do: 450
  def price(grams), do: 450 + div(grams - 1, 1000) * 120
end
```

and name both in `.sequent.exs`:

```text
[
  models: [
    {&Tariff.price/1, &TariffModel.price/1}
  ]
]
```

Your program still calls the real one. Only the proof reads the model, and it says so:

```text
proved_if  Parcel.total/1 never raises                        lib/parcel.ex:3
  if Tariff.price/1 behaves like its model TariffModel.price/1

Models from .sequent.exs:
  Tariff.price/1 behaves like its model TariffModel.price/1
    They were not compared. Running Tariff.price/1 can do more than give a result.
```

Take the last line seriously. Sequent never runs native code, so whether this model is right is up to you, and a test with some known
prices is a good idea. A model of a function that is pure Elixir is compared with it on hundreds of inputs. If they ever differ, you see
the input, and nothing that leans on the model counts.

A model does not have to say everything. It can call the real function for the cases that it leaves open. If it calls itself, it needs a
`@spec`.

## Give a regular expression one way through the text

This looks harmless:

```text
def trimmed(text), do: Regex.run(~r/^\s*(.*?)\s*$/, text)
```

A space can belong to the middle or to the end, and PCRE tries both, for each space. With a thousand of them and a new line behind, it gives up.
Since Elixir 1.20.5 that raises a `SystemLimitError`. Before, it counted as "no match", which is hardly better.

So Sequent proves that such a function returns only under the condition that the expression does. To get rid of the condition, let the
next character decide which way to go:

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

The usual way to write the first one is `[^@\s]+\.[^@\s]+` behind the `@`. There each dot can be the last one, and a text of 10,000 characters is
enough to make PCRE give up. For the most common tasks there is a function that needs no expression at all, such as `String.trim/1`.

## Write the missing step down

Some proofs need a fact that nobody mentioned. Sequent looks for such facts itself: it runs your functions with small inputs, and what
always comes out equal is proved and then used. When that is not enough, you may know the step. Write it as a
law, and name it with `uses:`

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

The law that you name is checked first. If it has no proof, the answer of the other one is `proved_if` and says so.

## Make the function smaller

A function with many branches one after the other has many ways through it, and all of them end up in one question. Split it where
one part does not need to know how the other one works, and give the parts a `@spec`, or an `@ensures`. What a function ensures is used where it
is called.

## Say less

Perhaps you do not need all of it. "The total is never more than the limit" is often easier than "the total is the
largest one that is possible", and it may be the part that matters.

## Leave it

An `unknown` is still worth having. The claim is written down, it is tried with hundreds of inputs on each run, and one day it may be
proved. To keep CI green, write it into `.sequent.exs` next to `mix.exs`, with a reason:

```elixir
[
  accept: [
    {Knapsack, :pick, 2, :ensures, "needs a fact about sorted input"}
  ]
]
```

The claim is `:law`, `:ensures`, `:never_raises` or `:keeps_spec`. Every report says how many claims are accepted. Once one of them is
proved, or no longer exists, `mix sequent` fails and names the line, so the list does not outlive its reasons. A claim that is refuted
fails in any case.

`mix sequent --allow unknown` does the same for every unknown at once. New ones then go by without a word.

If you know that it holds and want no proof, write `@trusted` with the reason above the function. It is then taken for granted, and each answer
that leans on it says so.
