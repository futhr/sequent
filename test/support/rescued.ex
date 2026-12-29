defmodule Sequent.Test.Rescued do
  @moduledoc """
  Laws that rescue what a function does wrong which calls itself.

  The code of such a function is not followed. A proof can take for granted that it returns, and then a `rescue` around it is never
  reached. That is only right if it really returns. `false_` marks a law that some call breaks, so it may never be `proved`, and an
  answer with a condition has to name one that is wrong. `true_` marks its twin, which has to be `proved`.
  """

  use Sequent

  # -- These raise, some of them for one input only ----------------------------------------------

  @spec always(non_neg_integer()) :: integer()
  def always(0), do: Enum.sum([:a])
  def always(n), do: always(n - 1)

  @spec at_the_end([integer()]) :: integer()
  def at_the_end([]), do: 0
  def at_the_end([4711]), do: raise("rare")
  def at_the_end([_ | rest]), do: at_the_end(rest)

  @spec throws(non_neg_integer()) :: integer()
  def throws(0), do: throw(:out)
  def throws(n), do: throws(n - 1)

  @spec ping(non_neg_integer()) :: integer()
  def ping(0), do: 0
  def ping(n), do: pong(n - 1)

  @spec pong(non_neg_integer()) :: integer()
  def pong(0), do: raise("lost")
  def pong(n), do: ping(n - 1)

  # It rescues itself, so only the call with zero raises.
  @spec behind(non_neg_integer()) :: integer()
  def behind(0), do: raise("zero")

  def behind(n) do
    behind(n - 1)
  rescue
    _ -> n
  end

  @spec each([integer()], (integer() -> integer())) :: integer()
  def each([], _), do: 0
  def each([first | rest], fun), do: fun.(first) + each(rest, fun)

  @spec strict(pos_integer()) :: pos_integer()
  def strict(1), do: 1
  def strict(n) when n > 1, do: strict(n - 1)

  # A promise about a result that never comes.
  @spec promised(non_neg_integer()) :: integer()
  @ensures result == 7
  def promised(0), do: raise("no")
  def promised(n), do: promised(n - 1)

  # -- These return ------------------------------------------------------------------------------

  @spec down(non_neg_integer()) :: integer()
  def down(0), do: 0
  def down(n), do: down(n - 1)

  @spec middle(non_neg_integer()) :: integer() | :failed
  def middle(n) do
    always(n)
  rescue
    _ -> :failed
  end

  # -- Laws --------------------------------------------------------------------------------------

  law false_always(n :: non_neg_integer()) do
    try do
      is_integer(always(n))
    rescue
      _ -> false
    end
  end

  law true_down(n :: non_neg_integer()) do
    try do
      is_integer(down(n))
    rescue
      _ -> false
    end
  end

  law false_rare(list :: [integer()]) do
    try do
      is_integer(at_the_end(list))
    rescue
      _ -> false
    end
  end

  law false_thrown(n :: non_neg_integer()) do
    try do
      is_integer(throws(n))
    catch
      _ -> false
    end
  end

  law false_mutual(n :: non_neg_integer()) do
    try do
      is_integer(ping(n))
    rescue
      _ -> false
    end
  end

  law false_behind(n :: non_neg_integer()) do
    try do
      is_integer(behind(n))
    rescue
      _ -> false
    end
  end

  law false_middle(n :: non_neg_integer()), do: middle(n) != :failed

  law false_unused(n :: non_neg_integer()),
    do:
      (
        _ = always(n)
        true
      )

  law false_handed(list :: [integer()]) do
    try do
      is_integer(each(list, &div(1, &1)))
    rescue
      _ -> false
    end
  end

  law true_handed(list :: [integer()]) do
    try do
      is_integer(each(list, &(&1 + 1)))
    rescue
      _ -> false
    end
  end

  law false_mapped(list :: [non_neg_integer()]) do
    try do
      is_list(Enum.map(list, &always/1))
    rescue
      _ -> false
    end
  end

  # The function returns for what its `@spec` allows, and this gives it more.
  law false_outside(n :: integer()) do
    try do
      is_integer(strict(n))
    rescue
      _ -> false
    end
  end

  law true_inside(n :: pos_integer()) do
    try do
      is_integer(strict(n))
    rescue
      _ -> false
    end
  end

  law false_promise(n :: non_neg_integer()) do
    try do
      promised(n) == 7
    rescue
      _ -> false
    end
  end

  law false_after(n :: non_neg_integer()) do
    try do
      is_integer(always(n))
    rescue
      _ -> n > 0
    after
      down(n)
    end
  end

  # What a law leans on, those lean on that use it.
  law false_lemma(n :: non_neg_integer()), do: always(n) == always(n)

  law false_by_lemma(n :: non_neg_integer()), uses: [:false_lemma] do
    try do
      always(n) == always(n)
    rescue
      _ -> false
    end
  end
end
