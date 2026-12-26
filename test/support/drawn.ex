defmodule Sequent.Test.Drawn do
  @moduledoc """
  Two protocols with implementations of every kind, and what can be said about their functions.

  What starts with `false_` has an input for which it is wrong.
  """

  defprotocol Shape do
    @moduledoc false
    @spec area(t()) :: number()
    def area(shape)

    @spec wider(t(), integer()) :: t()
    def wider(shape, by)
  end

  defprotocol Loud do
    @moduledoc false
    @fallback_to_any true
    @spec text(t()) :: String.t()
    def text(value)
  end

  defmodule Square do
    @moduledoc false
    defstruct side: 1
    @type t :: %__MODULE__{side: non_neg_integer()}
  end

  defmodule Box do
    @moduledoc false
    defstruct width: 1, height: 1
    @type t :: %__MODULE__{width: non_neg_integer(), height: non_neg_integer()}
  end

  # Without an implementation of its own.
  defmodule Lost do
    @moduledoc false
    defstruct [:side]
    @type t :: %__MODULE__{side: term()}
  end

  defimpl Shape, for: Any do
    defmacro __deriving__(module, _) do
      quote do
        defimpl Sequent.Test.Drawn.Shape, for: unquote(module) do
          def area(_), do: 7
          def wider(shape, _), do: shape
        end
      end
    end

    def area(_), do: -1
    def wider(shape, _), do: shape
  end

  defimpl Loud, for: Any do
    def text(_), do: "?"
  end

  defmodule Derived do
    @moduledoc false
    @derive [Shape, Loud]
    defstruct [:name]
    @type t :: %__MODULE__{name: String.t()}
  end

  defimpl Shape, for: Square do
    def area(%{side: side}), do: side * side
    def wider(square, by), do: %{square | side: abs(square.side + by)}
  end

  defimpl Shape, for: Box do
    def area(box), do: box.width * box.height
    def wider(box, by), do: %{box | width: abs(box.width + by)}
  end

  defimpl Shape, for: [Integer, Float] do
    def area(number), do: number
    def wider(number, by), do: number + by
  end

  defimpl Shape, for: Map do
    def area(_), do: 10
    def wider(map, by), do: Map.put(map, :by, by)
  end

  defimpl Loud, for: BitString do
    def text(value) when is_binary(value), do: "text"
    def text(_), do: "bits"
  end

  defimpl Loud, for: Atom do
    def text(_), do: "atom"
  end

  defimpl Loud, for: Square do
    def text(square), do: if(square.side > 1, do: "SQUARE", else: "square")
  end

  defmodule Laws do
    @moduledoc false
    use Sequent

    alias Sequent.Test.Drawn.Box
    alias Sequent.Test.Drawn.Lost
    alias Sequent.Test.Drawn.Loud
    alias Sequent.Test.Drawn.Shape
    alias Sequent.Test.Drawn.Square

    law true_square(square :: Square.t()), do: Shape.area(square) >= 0
    law true_fields(side :: integer()), do: Shape.area(%Square{side: side}) == side * side
    law true_changed(box :: Box.t()), do: Shape.area(%{box | width: 2}) == 2 * box.height
    law true_wider(box :: Box.t(), by :: integer()), do: Shape.wider(box, by).height == box.height
    law true_number(number :: integer()), do: Shape.area(number) == number
    law true_any_shape(shape :: Shape.t()), do: is_number(Shape.area(shape))
    law true_fallback(lost :: Lost.t()), do: Loud.text(lost) == "?"
    law true_list(list :: list()), do: Loud.text(list) == "?"

    law false_square(square :: Square.t()), do: Shape.area(square) > 0
    law false_box(box :: Box.t()), do: Shape.area(box) == box.width + box.height
    law false_any_shape(shape :: Shape.t()), do: Shape.area(shape) >= 0
    law false_lost(lost :: Lost.t()), do: is_number(Shape.area(lost))
    law false_anything(value :: term()), do: is_number(Shape.area(value))
    law false_fallback(value :: term()), do: Loud.text(value) == "?"
  end
end
