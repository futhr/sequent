defmodule Sequent.PurityTest do
  use ExUnit.Case, async: true

  alias Sequent.Program
  alias Sequent.Purity
  alias Sequent.Test.Samples

  setup_all do
    {:ok, program: Program.new()}
  end

  @pure [double: 1, even?: 1, odd?: 1, shout: 1, newest: 1, field: 1]
  @impure [
    tell: 2,
    each: 2,
    call: 1,
    module_call: 1,
    now: 0,
    zone: 1,
    setting: 0,
    wait: 0,
    known_atom: 1,
    cycle_a: 1,
    cycle_b: 1,
    picked: 1,
    by_module: 2
  ]

  test "functions that only compute are pure", %{program: program} do
    for {name, arity} <- @pure do
      assert Purity.pure?(program, {:new, Samples, name, arity}), "#{name}/#{arity}"
    end
  end

  test "functions that touch or read anything else are not", %{program: program} do
    for {name, arity} <- @impure do
      refute Purity.pure?(program, {:new, Samples, name, arity}), "#{name}/#{arity}"
    end
  end

  test "asking about one member of a cycle does not spoil the answer for another" do
    for first <- [:cycle_a, :cycle_b] do
      program = Program.new()
      refute Purity.pure?(program, {:new, Samples, first, 1})
      refute Purity.pure?(program, {:new, Samples, :cycle_a, 1})
      refute Purity.pure?(program, {:new, Samples, :cycle_b, 1})
    end
  end

  test "a function without code is not pure", %{program: program} do
    refute Purity.pure?(program, {:new, NoSuchModule, :run, 0})
  end
end
