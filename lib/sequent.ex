defmodule Sequent do
  @moduledoc """
  Contracts and laws for Elixir functions, checked by proof.

      defmodule Knapsack do
        use Sequent

        @requires limit >= 0
        @ensures Enum.sum(result) <= limit
        @spec pick([pos_integer()], integer()) :: [pos_integer()]
        def pick(sizes, limit)
        def pick([], _), do: []
        def pick([size | rest], limit) when size <= limit, do: [size | pick(rest, limit - size)]
        def pick([_ | rest], limit), do: pick(rest, limit)

        law picking_twice_changes_nothing(sizes :: [pos_integer()], limit :: non_neg_integer()) do
          pick(pick(sizes, limit), limit) == pick(sizes, limit)
        end
      end

  `mix sequent` checks them. The compiled module is the same, byte for byte, as one without `use Sequent`. So the
  dependency is needed only at compile time:

      {:sequent, "~> 0.1", only: [:dev, :test], runtime: false}

  With `only:`, production builds do not have Sequent, and `use Sequent` does not compile there. Leave `only:` out for
  modules that say `use Sequent`, and keep it when you only run `mix sequent --against` or `--sweep`.

  ## What can be written

  | Form | Meaning |
  |------|---------|
  | `@requires expr` | what callers must provide; it uses the names of the arguments |
  | `@ensures expr` | what the function promises; it can also use `result` |
  | `law name(x :: type) do ... end` | something that holds for all values, about one function or several |
  | `law name(x :: type), requires: expr do ... end` | the same, for the values that pass a condition |
  | `law name(x :: type), uses: [:other] do ... end` | the same, proved with the help of other laws of this module |
  | `defghost name(x), do: expr` | a helper for contracts and laws |
  | `@raises SomeError` | the function may raise this one on purpose, or one of a list; "never raises" is then about all others |
  | `@example call(1, 2)` | an input to try first, for conditions that random inputs rarely pass |
  | `@trusted "reason"` | no proof for the next function; what relies on it is `proved_if` |

  An expression holds only if it returns exactly `true`. If it raises, runs forever, or returns something else, it does
  not hold.

  Inside these expressions, `implies(a, b)` means "if `a`, then `b`". `b` is not looked at when `a` is false.

  The names of the arguments come from the function head. Without a head they come from the clauses, as long as these
  agree. A leading underscore does not count.

  ## When a law needs another one

  Many laws are proved without help, because missing steps are looked for. When one stays open, write down the step that you
  would explain to a colleague, and name it:

      law insert_keeps_order(x :: integer(), xs :: [integer()]), requires: sorted?(xs) do
        sorted?(insert(x, xs))
      end

      law sort_sorts(xs :: [integer()]), uses: [:insert_keeps_order], do: sorted?(sort(xs))

  The named law is proved too. If it cannot be, the answer says that everything depends on it.

  ## Options

    * `check: :contracts` - ask only what is written. Otherwise each public function with a `@spec` is also asked whether it
      can raise, and whether it keeps its `@spec`;
    * `at: false` - do not replace `@`, for modules in which another library does. Write `requires expr` and `ensures expr`
      instead, and in the same way `raises`, `example` and `trusted`.
  """

  @doc false
  defmacro __using__(opts), do: Sequent.Contract.setup(opts, __CALLER__)
end
