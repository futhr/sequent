defmodule Sequent.Test.Rare do
  @moduledoc """
  Failures that random arguments hardly ever hit. The name says what comes out: `bad` for one that is found, and `hidden` for one
  where the engine is too weak to name the arguments.
  """

  use Sequent

  defstruct [:amount, :limit, :kind]
  @type t :: %__MODULE__{amount: integer(), limit: integer(), kind: :plain | :gold}

  @type tree :: :leaf | {:node, tree(), integer(), tree()}

  @spec bad_tuple({integer(), integer()}) :: :ok
  def bad_tuple({a, b}) when a == 2 * b + 4321, do: raise("rare")
  def bad_tuple(_), do: :ok

  @spec bad_map(%{amount: integer(), limit: integer(), name: String.t()}) :: :ok
  def bad_map(%{amount: a, limit: l}) when a - 3 * l == 98_765, do: raise("rare")
  def bad_map(_), do: :ok

  @spec bad_struct(t()) :: 0..99
  def bad_struct(%{kind: :gold, amount: a, limit: l}) when a == l + 70_707, do: a
  def bad_struct(_), do: 0

  @spec bad_list([integer()]) :: :ok
  def bad_list([a, b, c | _]) when a + b == c and c > 1000, do: raise("rare")
  def bad_list(_), do: :ok

  @spec bad_options([{atom(), integer()}], %{optional(atom()) => integer()}) :: :ok
  def bad_options([{:limit, a} | _], %{limit: b}) when a == b + 1234, do: raise("rare")
  def bad_options(_, _), do: :ok

  @spec bad_tree(tree()) :: :ok
  def bad_tree({:node, {:node, _, a, _}, b, :leaf}) when a * 2 == b + 7001, do: raise("rare")
  def bad_tree(_), do: :ok

  @spec bad_text(String.t(), integer()) :: :ok
  def bad_text("order-" <> rest, n) when byte_size(rest) == n and n > 20, do: raise("rare")
  def bad_text(_, _), do: :ok

  @spec bad_result(:a | :b | :c, integer()) :: 0..100
  def bad_result(:c, n) when rem(n, 1009) == 77, do: n
  def bad_result(_, _), do: 0

  @spec fine_half(integer()) :: integer()
  def fine_half(n), do: div(n, 2)

  @spec fine_text(String.t()) :: integer()
  def fine_text(text), do: byte_size(text)

  # What the call gives is known to nobody but the VM. So the engine makes up a result, and it is not confirmed.
  @spec hidden_call(String.t()) :: :ok
  def hidden_call(text) do
    if :erlang.crc32(text) == 12_345, do: raise("rare"), else: :ok
  end

  # No random number passes, and one of those that do breaks the promise.
  @requires rem(code, 9973) == 17 and code > 100_000
  @ensures result != 16
  @spec bad_condition(integer()) :: integer()
  def bad_condition(code), do: div(code, 9973)

  @requires a * 3 == b * 5 + 100_001 and b > 0
  @ensures result > -40_000
  @spec true_condition(integer(), integer()) :: integer()
  def true_condition(a, b), do: a - b - 40_000

  @ensures result != 1000
  @spec bad_sum(integer(), integer()) :: integer()
  def bad_sum(a, b), do: 3 * a - 7 * b

  @spec keep(integer()) :: integer()
  def keep(48_213_777), do: 0
  def keep(n), do: n

  law bad_keep(n :: integer()) do
    keep(n) == n
  end

  law bad_function(f :: (integer() -> integer()), n :: integer()) do
    f.(n) != 91_919 or n < 5
  end

  law bad_lengths(a :: String.t(), b :: String.t()) do
    byte_size(a) != byte_size(b) or byte_size(a) != 777 or a == b
  end
end
