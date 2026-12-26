defmodule Sequent.Contract.Attribute do
  # The description is there, but not under the usual `@`, which means something else in this module.
  # credo:disable-for-this-file Credo.Check.Readability.ModuleDoc

  import Kernel, except: [@: 1]

  Kernel.@(
    moduledoc("""
    Takes `@requires`, `@ensures`, `@raises`, `@example` and `@trusted` out of the hands of `Kernel.@/1`.

    A module attribute is computed where it stands, and there the arguments of a function have no values. So these are
    kept as code. Every other attribute goes to Elixir as before.
    """)
  )

  Kernel.@(doc(false))

  defmacro @{kind, meta, [expression]}
           when kind in [:requires, :ensures, :raises, :example, :trusted],
           do: Sequent.Contract.wait(kind, meta, expression)

  defmacro @attribute, do: quote(do: Kernel.@(unquote(attribute)))
end
