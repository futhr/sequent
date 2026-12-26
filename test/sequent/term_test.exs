defmodule Sequent.TermTest do
  use ExUnit.Case, async: true
  doctest Sequent.Term

  alias Sequent.Term

  test "what is decided is not written down" do
    x = {:x, 1}
    assert Term.all([]) == true
    assert Term.any([]) == false
    assert Term.all([x, {:and, [x, {:x, 2}]}]) == {:and, [x, {:x, 2}]}
    # One of two opposites holds, and never both.
    assert Term.all([x, {:x, 2}, {:not, [x]}]) == false
    assert Term.any([{:not, [{:x, 2}]}, {:or, [x, {:x, 2}]}]) == true
    assert Term.if_then(x, 1, 1) == 1
    assert Term.if_then(x, false, true) == {:not, [x]}
    assert Term.equal({:I, [1]}, {:I, [x]}) == {:=, [1, x]}
    assert Term.equal({:I, [1]}, {:A, [1]}) == false
    assert Term.equal(:N, {:C, [x, x]}) == false
    assert Term.is(:I, {:I, [x]}) == true
    assert Term.is(:N, x) == {:=, [x, :N]}
    assert Term.field(:hd, {:C, [x, :N]}) == x
  end

  test "counting stops early" do
    deep = Enum.reduce(1..100_000, {:x, 0}, fn _, term -> {:not, [term]} end)
    refute Term.larger?({:=, [{:x, 1}, 2]}, 3)
    assert Term.larger?({:=, [{:x, 1}, 2]}, 2)
    assert Term.larger?(deep, 10)
  end
end
