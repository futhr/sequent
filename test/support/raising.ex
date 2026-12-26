defmodule Sequent.Test.Raising do
  @moduledoc """
  Functions that raise on purpose. The name says what the answer to "raises only" must be: `true` for `proved`, and
  `false` for anything else.
  """

  use Sequent

  defmodule Refused do
    @moduledoc "An exception with a field of its own."
    defexception [:amount]

    @impl Exception
    @spec message(Exception.t()) :: String.t()
    def message(%{amount: amount}), do: "#{amount} was refused"
  end

  defmodule Disguised do
    @moduledoc "Its `exception/1` makes another one."
    defexception [:message]

    @impl Exception
    @spec exception(term()) :: Exception.t()
    def exception(_), do: %ArgumentError{message: "another one"}
  end

  @type cart :: %{optional(atom()) => integer()}

  @raises ArgumentError
  @spec true_text(integer()) :: pos_integer()
  def true_text(n) when n > 0, do: n
  def true_text(n), do: raise(ArgumentError, "#{n} is not above 0")

  @raises [KeyError, Refused]
  @spec true_two(cart(), atom()) :: integer()
  def true_two(cart, name) do
    amount = Map.fetch!(cart, name)
    if amount < 0, do: raise(Refused, amount: amount), else: amount
  end

  @raises ArithmeticError
  @spec true_division(integer(), integer()) :: integer()
  def true_division(a, b), do: div(a, b)

  @raises FunctionClauseError
  @spec true_clause(integer()) :: :ok
  def true_clause(n) when n > 0, do: :ok

  @raises CaseClauseError
  @spec true_case(integer()) :: :ok
  def true_case(n) do
    case n do
      0 -> :ok
      1 -> :ok
    end
  end

  @raises CondClauseError
  @spec true_cond(integer()) :: :ok
  def true_cond(n) do
    cond do
      n > 0 -> :ok
      n < -5 -> :ok
    end
  end

  @raises MatchError
  @spec true_match([integer()]) :: integer()
  def true_match(list) do
    [first | _] = list
    first
  end

  @raises RuntimeError
  @spec true_plain(integer()) :: integer()
  def true_plain(n), do: if(n == 4711, do: raise("rare"), else: n)

  @raises Disguised
  @raises ArgumentError
  @spec true_disguised(integer()) :: integer()
  def true_disguised(n), do: if(n == 0, do: raise(Disguised), else: n)

  # What another function of the project raises counts too.
  @raises ArgumentError
  @spec true_through(integer()) :: pos_integer()
  def true_through(n), do: true_text(n - 1)

  # The first one is meant, and the second one never happens.
  @raises ArgumentError
  @spec true_order(integer()) :: integer()
  def true_order(n) do
    if n == 0, do: raise(ArgumentError)
    div(10, n)
  end

  # -- Something else is raised ------------------------------------------------------------------

  @raises KeyError
  @spec false_other(integer()) :: integer()
  def false_other(n), do: if(n == 4711, do: raise("rare"), else: n)

  @raises Disguised
  @spec false_disguised(integer()) :: integer()
  def false_disguised(n), do: if(n == 0, do: raise(Disguised), else: n)

  # Here the other one comes first.
  @raises ArgumentError
  @spec false_order(integer()) :: integer()
  def false_order(n) do
    part = div(10, n)
    if n == 0, do: raise(ArgumentError), else: part
  end

  @raises ArgumentError
  @spec false_division(integer(), integer()) :: integer()
  def false_division(a, b) when a > 0, do: div(a, b)
  def false_division(_, _), do: raise(ArgumentError)

  # The error is caught, and another one takes its place.
  @raises ArgumentError
  @spec false_replaced(integer()) :: integer()
  def false_replaced(n) do
    if n == 7, do: raise(ArgumentError), else: n
  rescue
    # credo:disable-for-next-line Credo.Check.Warning.RaiseInsideRescue
    ArgumentError -> raise "replaced"
  end

  @raises ArgumentError
  @spec false_thrown(integer()) :: integer()
  def false_thrown(n), do: if(n == 7, do: throw(:out), else: n)

  # `Enum.join/2` calls a protocol, and what that raises is written elsewhere.
  @raises ArgumentError
  @spec false_library([integer() | {integer()}]) :: String.t()
  def false_library(list), do: Enum.join(list, ",")

  # It never comes to an end for a number below 0.
  @raises ArgumentError
  @spec false_endless(integer()) :: integer()
  def false_endless(0), do: raise(ArgumentError)
  def false_endless(n), do: false_endless(n - 1)

  # -- Nothing is said about it ------------------------------------------------------------------

  @spec fetch!(cart(), atom()) :: integer()
  def fetch!(cart, name) do
    case cart do
      %{^name => amount} -> amount
      _ -> raise "there is no #{name}"
    end
  end

  # This one breaks its `@spec`.
  @spec wrong!(integer()) :: pos_integer()
  def wrong!(n), do: if(n == 4711, do: raise("rare"), else: n)
end
