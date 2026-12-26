defmodule Sequent.Test.Silent do
  @moduledoc """
  Functions that never return. What is claimed about their results holds for all of them, and says nothing.
  """

  use Sequent

  @ensures result > 0
  @spec later(integer()) :: integer()
  def later(n), do: raise("not written yet: #{n}")

  # Its `@spec` says that it raises, and that is a claim worth proving.
  @spec stop(integer()) :: no_return()
  def stop(n), do: raise("stopped at #{n}")

  # It returns for one number and its negative, 48,142. That number does not stand here, or the runs would try it.
  @ensures result == 1
  @spec rare(integer()) :: integer()
  def rare(n) when n * n == 2_317_652_164, do: 1
  def rare(n), do: raise("no: #{n}")

  # This one is given `later/1` and does return. The `@spec` of `later/1` is kept, if only because nothing breaks it.
  @spec careful(integer()) :: integer()
  def careful(n) do
    later(n)
  rescue
    _ -> n
  end
end
