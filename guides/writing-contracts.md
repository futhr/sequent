# Writing contracts and laws

Suppose a venue has `free` seats left. The booking code can admit fewer people than
that, but it must never admit more. Write the limit next to the function that enforces it.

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

The `@spec` defines the inputs. The `@ensures` expression relates the return value,
`result`, to the number of seats. A function head gives the arguments stable names
even when the clauses use different patterns.

## Restrict inputs with `@requires`

Use a precondition for a requirement that callers must meet. For example, splitting
a payment requires at least one recipient.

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

Sequent checks `each/2` for positive values of `people`. It also checks that
`couple/1` respects the precondition when it calls `each/2`. Look at the end of the
report for callers that weren't checked.

A precondition can make valid examples hard to find. For example, a generated
checksum will rarely match a generated string. Supply a valid call with `@example`.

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

Sequent tries each `@example` before generating other arguments. Examples specify
inputs. Use `@ensures` to describe the expected output.

A precondition adds no runtime check. Validate untrusted inputs with guards or
return an error before calling the function.

## Describe the result with `@ensures`

A discount must keep the price within bounds. A second condition can cover rounding.
If the discount amounts to less than one cent, the price can stay the same.

```elixir
defmodule Discount do
  use Sequent

  @ensures result >= 0 and result <= price
  @ensures percent == 0 or price == 0 or result < price or price * percent < 100
  @spec apply_to(non_neg_integer(), 0..100) :: integer()
  def apply_to(price, percent), do: price - div(price * percent, 100)
end
```

Each `@ensures` gets its own verdict. Splitting independent requirements makes it
easier to see which one failed. A claim about the result alone can't tell you whether
the function raises. Check the exception verdict too.

Useful contracts often describe what a caller can rely on. For instance, the shares
of a payment should add up to the total, or a filter should return only permitted
records. Copying the implementation into a contract can repeat the same mistake.

## Relate calls with `law`

In the [payment Livebook](../notebooks/split-cents.livemd), a law catches a rounding
error that the types of the two transfers alone would miss.

A run-length encoder groups consecutive copies of an item. The law below checks
that decoding restores the original list, including its order and duplicates.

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

The body must return exactly `true` for every allowed input. A law can call private
functions in the same module. Restrict its inputs with `requires:` when a property
only makes sense under a condition.

For example, clamping a number should put it inside the interval. Clamping it
again should leave it there. Both laws assume the lower bound comes first.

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

The `Offer` protocol lets each implementation calculate its own discount. The law
requires every implementation in the project to keep the discount within the price.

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

Give each struct a `@type t`. Here `Sale.t()` limits the percentage to 100. At 150%,
the law would fail. Sequent can enumerate implementations of a project protocol.
A dependency's protocol may have implementations outside the project.

## Define a helper with `defghost`

The insertion contract needs a definition of “sorted”. Use `defghost` when only the
proof needs the helper. The compiler leaves it out of the executable code.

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

Returning `[]` would satisfy this contract. A second condition such as
`length(result) == length(list) + 1` rules out that mistake, though it still allows
an implementation that replaces an element or inserts the wrong value.

## Choose expressions

Use pure functions, operators, comprehensions and pattern matching. If a contract
depends on the clock, a file or another effect, pass the value in as an argument.
A contract expression that raises on an allowed input fails.

By default, Sequent also checks for unexpected exceptions and verifies return types
on public functions with a `@spec`. To check only explicit claims, use
`use Sequent, check: :contracts`.

## Allow an expected exception

Functions with names ending in `!` skip the automatic exception check. For other
functions, name the allowed exception with `@raises`.

```elixir
defmodule Prices do
  use Sequent

  @raises ArgumentError
  @spec per_piece(integer(), integer()) :: integer()
  def per_piece(_, 0), do: raise(ArgumentError, "there has to be at least one piece")
  def per_piece(total, pieces), do: div(total, pieces)
end
```

Without the first clause, `div(1, 0)` raises `ArithmeticError`, which the contract
doesn't allow. To allow several exceptions, pass a list such as
`@raises [ArgumentError, KeyError]`.

## Record an assumption

`@trusted "the table was checked by hand"` skips proof for the next function. Give
a reason that a reviewer can evaluate. Sequent still reports failures found in trials.
A proof that relies on the assumption is conditional.

## Keep laws in your test build

A library can keep Sequent out of its production build by placing laws in a test
support module. These laws can call public functions only.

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

For a local checkout, add `{:sequent, path: "../sequent", only: :test, runtime: false}`
to your dependencies and include `test/support` in the test environment's
`elixirc_paths`. Remove `use Sequent` and the inline laws from the production
`Window` module. Run `MIX_ENV=test mix sequent`.

## Test the claim itself

Try a deliberate mistake. For instance, change `insert/2` to always return the
empty list. If the check still passes, decide which property the contract missed.

[Investigate an unknown verdict](when-it-says-unknown.md)
