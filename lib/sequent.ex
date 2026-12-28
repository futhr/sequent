defmodule Sequent do
  @moduledoc """
  Defines contracts and laws for checking Elixir code with `mix sequent`.

  Review a rule once and check it again after each patch, whether a developer
  or a coding agent wrote the change. Sequent tries to prove the rule for
  every allowed input. If a call breaks it, the report includes the arguments
  that failed on the BEAM. An `unknown` verdict leaves the claim open.

  See [Reviewing a patch from a coding agent](reviewing-agent-changes.html)
  for a check that also catches changes to the requirement.

  A contract connects a function's arguments to its return value. For example, a list of
  items selected for a knapsack must fit within its weight limit.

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

  Run `mix sequent --all` to see each verdict, or use `Sequent.ExUnit` to check the
  claims with `mix test`.

  The compiler needs Sequent wherever you compile a module with `use Sequent`. Keep
  `runtime: false` on the dependency. The contracts add no runtime checks. Validate
  external input before calling a function that relies on `@requires`.

  ## Contracts

  The `@spec` sets the input types. Add a function head when clauses use different names
  for the same argument. In the example, `def pick(sizes, limit)` gives both arguments
  names that the contract can use.

  | Attribute | Purpose |
  |-----------|---------|
  | `@requires expr` | Restrict the allowed inputs and place a condition on callers. |
  | `@ensures expr` | Check a property of the arguments and the return value, named `result`. |
  | `@raises SomeError` | Allow one exception or a list of exceptions. Other exceptions still count as failures. |
  | `@example pick([3], 5)` | Try this call first. Useful when few inputs satisfy `@requires`. |
  | `@trusted "reason"` | Skip the proof. Claims that depend on this assumption are conditional. |

  A condition must return exactly `true`. Inside a contract or law, `implies(a, b)` skips
  `b` when `a` is false. Use `defghost` for helpers needed only by the checks.

  ## Laws

  A law describes a relationship between calls. The law above asks whether running
  `pick/2` again on its own result changes the list. Its typed arguments cover every
  list of positive integers and every non-negative limit.

  Use `requires:` to restrict the inputs to a law. Use `uses:` to name another law
  in the same module that helps establish it.

      law insert_keeps_order(x :: integer(), xs :: [integer()]), requires: sorted?(xs) do
        sorted?(insert(x, xs))
      end

      law sort_sorts(xs :: [integer()]), uses: [:insert_keeps_order], do: sorted?(sort(xs))

  Sequent checks the supporting law and reports any unresolved assumptions.

  A law can name a list of modules with `tactics:`. Each implements
  `Sequent.Tactic` and proposes steps at compile time. Sequent checks
  the steps when automatic search leaves the law open.
  See [Extend Sequent](extensions.html).

  ## Options

    * `check: :contracts` checks only explicit claims. By default Sequent also checks
      public functions with a `@spec` for unexpected exceptions and return type errors.
    * `at: false` leaves `@` available to other macros. Write `requires expr` and
      `ensures expr` instead of attributes. The same applies to `raises`, `example` and `trusted`.
  """

  @doc false
  defmacro __using__(opts), do: Sequent.Contract.setup(opts, __CALLER__)
end
