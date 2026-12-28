defmodule Sequent.Test.Switches do
  @moduledoc false

  use Sequent, check: :contracts

  # A pulse toggles the lamp. The marker leaves it alone.
  def lamp([], state), do: state
  def lamp([:pulse | xs], :dark), do: lamp(xs, :lit)
  def lamp([:pulse | xs], :lit), do: lamp(xs, :dark)
  def lamp([:mark | xs], state), do: lamp(xs, state)

  def parity([]), do: false
  def parity([:pulse | xs]), do: not parity(xs)
  def parity([:mark | xs]), do: parity(xs)

  def missed([:mark, :pulse | _]), do: :dark
  def missed(xs), do: lamp(xs, :dark)

  def broken([:pulse, :mark | _]), do: raise(ArgumentError)
  def broken(xs), do: lamp(xs, :dark)

  def late([1, 1, 1, 1, 1 | _]), do: false
  def late(_), do: true

  law agrees(xs :: [:mark | :pulse]) do
    lamp(xs, :dark) == :lit == parity(xs)
  end

  law lost_pulse(xs :: [:mark | :pulse]) do
    missed(xs) == :lit == parity(xs)
  end

  law unused_failure(xs :: [:mark | :pulse]) do
    _ = broken(xs)
    lamp(xs, :dark) == :lit == parity(xs)
  end

  law wrong_base(xs :: [:mark | :pulse]), do: xs != []
  law later(xs :: [0 | 1]), do: late(xs)
  law extra(xs :: [:mark | :pulse | integer()]), do: lamp(xs, :dark) in [:lit, :dark]
end
