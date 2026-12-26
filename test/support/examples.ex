defmodule Sequent.Test.Examples do
  @moduledoc """
  Functions with inputs that random ones do not reach. The name says what comes out when the examples are tried: `bad` for a
  function that breaks what is written, and `wrong` for one that does not accept its example.
  """

  use Sequent

  defstruct [:code, :kind]
  @type t :: %__MODULE__{code: integer(), kind: atom()}

  # One number of 9973 passes, and only one of those breaks the promise.
  @requires rem(code, 9973) == 17 and code > 100_000
  @example bad_rare(16 * 9973 + 17)
  @ensures result != 16
  @spec bad_rare(integer()) :: integer()
  def bad_rare(code), do: div(code, 9973)

  # Without an example nothing can be tried, because no input is found that passes.
  @requires :erlang.crc32(text) == 12_345
  @ensures result != 16
  @spec alone_rare(String.t()) :: integer()
  def alone_rare(text), do: byte_size(text)

  # The second one is what breaks it, and it is made with the code of this module.
  @example bad_struct(%__MODULE__{code: 1, kind: :plain})
  @example bad_struct(made())
  @spec bad_struct(t()) :: 0..99
  def bad_struct(%{code: code}), do: if(rem(code, 100_003) == 77, do: code, else: 0)

  defghost made(), do: %__MODULE__{code: 7 * 100_003 + 77, kind: :made}

  @example bad_private(5_000_011)
  @ensures result
  @spec bad_private(integer()) :: boolean()
  defp bad_private(n), do: rem(n, 5_000_011) != 0 or n == 0

  @spec uses_it(integer()) :: boolean()
  def uses_it(n), do: bad_private(n)

  @requires n > 0
  @example wrong_condition(0)
  @example wrong_condition(1)
  @ensures result > 0
  @spec wrong_condition(integer()) :: integer()
  def wrong_condition(n), do: n

  @example wrong_type(:a)
  @ensures result == n
  @spec wrong_type(integer()) :: integer()
  def wrong_type(n), do: n

  @example wrong_raises(div(1, String.length("")))
  @spec wrong_raises(integer()) :: integer()
  def wrong_raises(n), do: n

  @example wrong_effect(System.unique_integer())
  @spec wrong_effect(integer()) :: integer()
  def wrong_effect(n), do: n

  # The example is of the second clause of the `@spec`.
  @example fine_clauses(:a)
  @spec fine_clauses(integer()) :: integer()
  @spec fine_clauses(atom()) :: atom()
  def fine_clauses(x), do: x
end
