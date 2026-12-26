defmodule Sequent.PurityTest do
  use ExUnit.Case, async: true

  alias Sequent.Program
  alias Sequent.Purity
  alias Sequent.Test.Samples
  alias Sequent.Test.Versions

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

  test "what can be run without harm is more than what is pure" do
    code = """
    defmodule Harm do
      def dictionary(x), do: Process.put(:seen, [x | Process.get(:seen, [])])
      def calls(list, fun), do: Enum.map(list, fun)
      def calls_directly(fun), do: fun.(1)
      def through(x), do: dictionary(x)

      def of_module(module), do: module.name()
      def by_name(name), do: apply(:erlang, name, [])
      def captured(module), do: Function.capture(module, :halt, 0).()
      def unpacked(binary), do: :erlang.binary_to_term(binary).()
      def sends(x), do: send(self(), x)
      def waits, do: receive(do: (x -> x))
      def file(name), do: File.rm(name)
      def hidden(x), do: {x, &File.rm/1}
      def deep(x), do: [x, file(x)]
    end
    """

    program = Program.new(new: Versions.compile(code), own: [Harm])

    harmless? = fn name, arity -> Purity.harmless?(program, {:new, Harm, name, arity}) end
    pure? = fn name, arity -> Purity.pure?(program, {:new, Harm, name, arity}) end

    for {name, arity} <- [dictionary: 1, calls: 2, calls_directly: 1, through: 1] do
      assert harmless?.(name, arity), "#{name} is harmless"
      refute pure?.(name, arity), "#{name} is not pure"
    end

    for {name, arity} <- [
          of_module: 1,
          by_name: 1,
          captured: 1,
          unpacked: 1,
          sends: 1,
          waits: 0,
          file: 1,
          hidden: 1,
          deep: 1
        ] do
      refute harmless?.(name, arity), "#{name} may do harm"
    end
  end
end
