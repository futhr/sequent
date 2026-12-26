defmodule Sequent.Test.Models do
  @moduledoc """
  Functions that are not understood, right and wrong models for them, and functions that need these.
  """

  defmodule Real do
    @moduledoc "What these give is not understood, or depends on something outside."

    @doc "The number of elements, on a detour through text."
    @spec amount([integer()]) :: integer()
    def amount(list),
      do:
        list
        |> Enum.map_join(",", &Integer.to_string/1)
        |> String.split(",", trim: true)
        |> length()

    @doc "Raises for 0."
    @spec share(integer()) :: integer()
    def share(number), do: div(100, number |> Integer.to_string() |> String.to_integer())

    @doc "Another number each time. It tells the process with this name, so a test sees whether it was run."
    @spec tell(integer()) :: integer()
    def tell(number) do
      send(:sequent_models_test, {:told, number})
      number + System.unique_integer()
    end
  end

  defmodule Model do
    @moduledoc "What the functions of `Real` give. The names say which of them are wrong."

    @spec amount([integer()]) :: non_neg_integer()
    def amount([]), do: 0
    def amount([_ | rest]), do: 1 + amount(rest)

    def wrong_from_four([]), do: 0
    def wrong_from_four([_]), do: 1
    def wrong_from_four([_, _]), do: 2
    def wrong_from_four(_), do: 3

    def share(number), do: div(100, number)

    def wrong_for_zero(0), do: 0
    def wrong_for_zero(number), do: div(100, number)

    def tell(number), do: number

    @doc "Hands everything to the real function, so it says nothing."
    def tell_as_it_is(number), do: Real.tell(number)
  end

  defmodule User do
    @moduledoc "Its claims hold only because of what a model says."

    use Sequent

    law amounts_add_up(a :: [integer()], b :: [integer()]) do
      Real.amount(a ++ b) == Real.amount(a) + Real.amount(b)
    end

    @ensures result >= length(list)
    @spec more([integer()]) :: integer()
    def more(list), do: Real.amount(list) + 1

    @doc "Calls itself, so its own `@spec` and its end rest on the model too."
    @spec total([pos_integer()]) :: non_neg_integer()
    def total([]), do: 0
    def total([number | rest]), do: Real.share(number) + total(rest)

    @spec twice([integer()]) :: non_neg_integer()
    def twice(list), do: 2 * Real.amount(list)

    @spec shared(pos_integer()) :: 0..100
    def shared(number), do: Real.share(number)

    @spec both(integer()) :: true
    def both(number), do: Real.tell(number) == Real.tell(number)

    @spec without(integer()) :: integer()
    def without(number), do: number + 1
  end
end
