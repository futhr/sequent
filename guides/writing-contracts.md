# Writing contracts and laws

A contract says what one function needs and what it promises. A law says something about one or more functions that holds for all values.
Both are written in Elixir, next to the code. Neither ends up in the compiled module.

```elixir
defmodule Seats do
  use Sequent

  @ensures length(result) <= free
  @spec admit([String.t()], non_neg_integer()) :: [String.t()]
  def admit(waiting, free)
  def admit(_, 0), do: []
  def admit([], _), do: []
  def admit([first | rest], free), do: [first | admit(rest, free - 1)]
end
```

Every function with a contract needs a `@spec`, because that says which values are meant. "For all values" means for all that the `@spec`
allows. The contract uses the names of the arguments. When the clauses do not agree on a name, add a head that gives it, as here.

## What a function needs: `@requires`

Write down what callers have to make sure of and what the `@spec` cannot say.

```elixir
defmodule Shares do
  use Sequent

  @requires people > 0
  @ensures result * people <= cents
  @spec each(non_neg_integer(), integer()) :: non_neg_integer()
  def each(cents, people), do: div(cents, people)

  @spec couple(non_neg_integer()) :: non_neg_integer()
  def couple(cents), do: each(cents, 2)
end
```

`each/2` is checked only for values that pass. In return, each caller has to keep the condition. `couple/1` is asked about that too,
although nothing is written above it: a call that breaks a `@requires` counts as a failure of the caller. Callers that nobody asks about
are listed at the end of the report.

Before anything is proved, a claim is tried with random arguments that pass the condition. When few of them do, the solver calculates more. It
manages `people * 7 == cents + 3`, but not everything:

```elixir
defmodule Labels do
  use Sequent

  # The number on a label is there to find typing errors.
  @requires :erlang.crc32(text) == number
  @example read("box", 145_311_802)
  @ensures result == text
  @spec read(String.t(), non_neg_integer()) :: String.t()
  def read(text, number) when is_integer(number), do: text
end
```

When Sequent says that it found no input that passes, write one down with `@example`. It is a call of the function below it, and it is
tried before all others. There can be several. What the function returns is not part of the example. That is what `@ensures` is for.

Nothing checks a `@requires` when your program runs. For values that come from outside, such as a form or a request, write a guard or
return an error.

## What a function promises: `@ensures`

`result` is what the function returned. All arguments are there too, so you can say how the two belong together:

```elixir
defmodule Discount do
  use Sequent

  @ensures result >= 0 and result <= price
  @ensures percent == 0 or price == 0 or result < price or price * percent < 100
  @spec apply_to(non_neg_integer(), 0..100) :: integer()
  def apply_to(price, percent), do: price - div(price * percent, 100)
end
```

You can write as many as you like. Each gets an answer of its own, so several small ones tell you more than one that joins them
with `and`.

The promise is about what comes back. If the function raises, `@ensures` is not broken, but the answer "never raises" is.

### Good promises

The best ones say what must never happen, in the words you would use to explain the function:

  * nothing is lost: the parts add up to the total, or the list has as many elements as before;
  * a limit is kept: never more than is there, never below zero;
  * someone gets nothing that they should not: whatever is returned was allowed;
  * order is kept, or nothing appears twice.

A promise that repeats the code in other words is of little use, because it has the same mistake as the code.

## What holds for all values: `law`

Some things are about several functions, or about one that is called twice:

```elixir
defmodule Encoding do
  use Sequent

  @type run :: {atom(), pos_integer()}

  @spec pack([atom()]) :: [run()]
  def pack([]), do: []
  def pack([item | rest]), do: add(item, pack(rest))

  @spec add(atom(), [run()]) :: [run()]
  defp add(item, [{item, count} | rest]), do: [{item, count + 1} | rest]
  defp add(item, runs), do: [{item, 1} | runs]

  @spec unpack([run()]) :: [atom()]
  def unpack([]), do: []
  def unpack([{item, 1} | rest]), do: [item | unpack(rest)]
  def unpack([{item, count} | rest]), do: [item | unpack([{item, count - 1} | rest])]

  law nothing_is_lost(items :: [atom()]) do
    unpack(pack(items)) == items
  end
end
```

A law has a name, variables with types, and a body. It holds when the body returns exactly `true` for all values. `nil`, or any other value,
does not count.

Laws that turn up again and again:

  * there and back: `decode(encode(x)) == x`;
  * twice is once: `clean(clean(x)) == clean(x)`;
  * order does not matter: `merge(a, b) == merge(b, a)`;
  * two ways to the same place: the fast version equals the simple one.

A law can have a condition too, with `requires:` after its variables. Private functions can be used in a law of the same module.

```elixir
defmodule Window do
  use Sequent

  @spec clamp(integer(), integer(), integer()) :: integer()
  def clamp(x, low, high), do: x |> max(low) |> min(high)

  law stays_inside(x :: integer(), low :: integer(), high :: integer()), requires: low <= high do
    y = clamp(x, low, high)
    low <= y and y <= high
  end

  law twice_is_once(x :: integer(), low :: integer(), high :: integer()), requires: low <= high do
    clamp(clamp(x, low, high), low, high) == clamp(x, low, high)
  end
end
```

### Laws for a protocol

A protocol says which functions there are, and nothing about what they have to do. That is often written in its documentation: "the discount
is never larger than the price". A law can say it, and then it is checked for each implementation in your project, also for those that
somebody adds next year:

```elixir
defprotocol Offer do
  @spec discount(t(), non_neg_integer()) :: non_neg_integer()
  def discount(offer, price)
end

defmodule Coupon do
  defstruct [:cents]
  @type t :: %__MODULE__{cents: non_neg_integer()}

  defimpl Offer do
    def discount(coupon, price), do: min(coupon.cents, price)
  end
end

defmodule Sale do
  defstruct [:percent]
  @type t :: %__MODULE__{percent: 0..100}

  defimpl Offer do
    def discount(sale, price), do: div(price * sale.percent, 100)
  end
end

defmodule OfferLaws do
  use Sequent

  law never_more_than_the_price(offer :: Offer.t(), price :: non_neg_integer()) do
    Offer.discount(offer, price) <= price
  end
end
```

`Offer.t()` stands for every value that has an implementation. Give each struct a `@type t`, because the law relies on it: with a `percent` of
150 it would be wrong. This works for protocols of your own project. One that comes from a package can have implementations that nobody
here knows.

## Helpers for contracts only: `defghost`

A good contract often needs a word that the code itself has no use for, such as "sorted". Give it a name with `defghost`. It is written like
a function, and like the contracts it is left out of the compiled module.

```elixir
defmodule Sorted do
  use Sequent

  defghost sorted?([]), do: true
  defghost sorted?([_]), do: true
  defghost sorted?([a, b | rest]), do: a <= b and sorted?([b | rest])

  @requires sorted?(list)
  @ensures sorted?(result)
  @spec insert([integer()], integer()) :: [integer()]
  def insert(list, x)
  def insert([], x), do: [x]
  def insert([y | rest], x) when x <= y, do: [x, y | rest]
  def insert([y | rest], x), do: [y | insert(rest, x)]
end
```

This says that the result is in order. It does not say that nothing was lost: a version that returns `[]` would pass. A second `@ensures`,
such as `length(result) == length(list) + 1`, closes that gap. Each `@ensures` gets its own answer.

## What you can use in them

Everything that only reads values: operators, functions of your own project, `Enum`, `Map`, comprehensions, `case`. It must not do anything, such as
read a file or ask for the time. What does is not run, and the answer says which call it was.

An expression has to return. If a contract itself raises for some value, it does not hold for that value.

## What you get without writing anything

`use Sequent` also asks two questions about each public function with a `@spec`: can it raise, and does it return what the `@spec` says? If a
module is not ready for that, write `use Sequent, check: :contracts`. Then only what you wrote is checked. Functions whose name ends in
`!` may raise and are not asked about it.

## Errors that are meant

Some functions raise on purpose. A name that ends in `!` says so, and then nobody asks whether the function raises. For all others, name the
exception:

```elixir
defmodule Prices do
  use Sequent

  @raises ArgumentError
  @spec per_piece(integer(), integer()) :: integer()
  def per_piece(_, 0), do: raise(ArgumentError, "there has to be at least one piece")
  def per_piece(total, pieces), do: div(total, pieces)
end
```

The claim is now that `per_piece/2` raises only `ArgumentError`. Without the first clause it would be refuted, because `div(1, 0)` raises an
`ArithmeticError`. Several exceptions go into a list, as in `@raises [ArgumentError, KeyError]`.

## When you want no proof

`@trusted "the table was checked by hand"` above a function says: take it for granted. The text is the reason, and there has to be one. The
function is still run, and a failure is still shown. The answer is then `proved_if`, and so is each answer that leans on it, so nobody takes it
for a proof.

## A library that should not depend on Sequent

Contracts stand next to the code, so the module says `use Sequent`, and whoever compiles it needs Sequent. For a library that others install you
may not want that. Then put laws into a module that is compiled only for your tests:

<!-- needs Window -->
```elixir
# test/support/window_laws.ex
defmodule WindowLaws do
  use Sequent

  law stays_inside(x :: integer(), low :: integer(), high :: integer()), requires: low <= high do
    Window.clamp(x, low, high) in low..high
  end
end
```

With `{:sequent, "~> 0.1", only: :test, runtime: false}` in `mix.exs`, and `test/support` among the folders that are compiled for tests, check them
with `MIX_ENV=test mix sequent`. Such a law can call public functions only, and the proof of another claim cannot lean on it. For everything else it is as good
as a contract.

## A contract can be wrong too

A proof says that the code does what you wrote. It cannot say that you wrote what you meant. So read a contract as you would read a test: is
there a wrong version of this function that would still pass?

You can try it. Break the function on purpose and run `mix sequent`. If all stays `proved`, the contract says less than you think.

Next: [When the answer is unknown](when-it-says-unknown.md).
