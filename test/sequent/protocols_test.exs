defmodule Sequent.ProtocolsTest do
  use ExUnit.Case, async: true

  alias Sequent.Check
  alias Sequent.Eval.Call
  alias Sequent.Program
  alias Sequent.State
  alias Sequent.Test.Concrete
  alias Sequent.Test.Drawn
  alias Sequent.Test.Drawn.Box
  alias Sequent.Test.Drawn.Derived
  alias Sequent.Test.Drawn.Laws
  alias Sequent.Test.Drawn.Lost
  alias Sequent.Test.Drawn.Loud
  alias Sequent.Test.Drawn.Shape
  alias Sequent.Test.Drawn.Square
  alias Sequent.Test.Versions
  alias Sequent.Test.World

  @moduletag :soundness

  @values [
    0,
    -3,
    2.5,
    nil,
    :a,
    Square,
    "",
    "ab",
    [],
    [1],
    {},
    {Square, 1},
    %{},
    %{side: 2},
    %{"__struct__" => Square},
    # No struct, because the name of one is an atom.
    %{__struct__: 1, side: 2},
    %{__struct__: "Square"},
    # Structs of a module that is not there.
    %{__struct__: :none},
    %{__struct__: nil},
    %Square{side: 3},
    # What the compiler would not let through. The implementation is called for it all the same.
    %{__struct__: Square},
    %{__struct__: Square, side: 3, more: 1},
    %{__struct__: Box, width: 2},
    %Box{width: 2, height: 5},
    %Derived{name: "d"},
    %Lost{side: 1},
    1..3
  ]

  @mine for module <- [Drawn, Shape, Loud, Square, Box, Lost, Derived, Laws],
            do: module

  defp program do
    {:ok, all} = :application.get_key(:sequent, :modules)
    drawn = Enum.filter(all, &String.starts_with?("#{&1}", "#{Drawn}"))
    assert @mine -- drawn == []
    assert Shape.Any in drawn
    Program.new(own: drawn)
  end

  test "the clauses do what the VM does, for values of every kind" do
    state = State.new(program(), repeatable: true)

    results =
      for {module, name, arguments} <-
            for(value <- @values, do: {Shape, :area, [value]}) ++
              for(value <- @values, by <- [2, :a], do: {Shape, :wider, [value, by]}) ++
              for(value <- @values, do: {Loud, :text, [value]}) do
        {real, []} = World.watch(fn -> apply(module, name, arguments) end)
        {values, state} = Enum.map_reduce(arguments, state, &Concrete.hidden(&2, &1))
        {value, state} = Call.named(state, {:new, module, name, length(arguments)}, values)

        case Concrete.run(state, value) do
          {:known, read, []} ->
            assert {module, name, arguments, read} == {module, name, arguments, real}
            :known

          {:open, _} ->
            {name, arguments}
        end
      end

    # What `2.5 + 2` gives is left open.
    assert Enum.reject(results, &(&1 == :known)) == [wider: [2.5, 2]]
  end

  @tag :engine
  test "claims about a protocol of the project are settled, and none of the false ones is proved" do
    {:ok, answers} = Check.run(program(), [Laws], jobs: 4)
    answers = for %{claim: {:law, {_, name, _}}} = answer <- answers, do: {"#{name}", answer}
    assert length(answers) == 14

    for {name, answer} <- answers do
      expected = if String.starts_with?(name, "true_"), do: :proved, else: :refuted
      assert {name, answer.verdict} == {name, expected}
    end
  end

  test "`t()` of a protocol means what has an implementation, unless everything has one" do
    assert {{:type, _, :union, types}, [], :type} = Program.type(program(), :new, Shape, {:t, 0})
    # Two numbers, maps, and three structs.
    assert length(types) == 6
    assert {{:type, _, :term, []}, [], _} = Program.type(program(), :new, Loud, {:t, 0})
  end

  test "nothing is followed while two versions are compared" do
    source = """
    defprotocol Sound do
      def of(animal)
    end

    defimpl Sound, for: Atom do
      def of(_), do: "moo"
    end
    """

    [one, two] = [
      Versions.single(source, own: [Sound, Sound.Atom]),
      Versions.program(source, source)
    ]

    assert inspect(Program.clauses(one, {:new, Sound, :of, 1})) =~ "is_atom"
    refute inspect(Program.clauses(two, {:new, Sound, :of, 1})) =~ "is_atom"
  end

  test "a protocol of a package can have more implementations than are known here" do
    program = Program.new(own: [Square])
    clauses = Program.clauses(program, {:new, Shape, :area, 1})
    refute inspect(clauses) =~ "is_integer"
    assert {{:type, _, :term, []}, [], _} = Program.type(program, :new, Shape, {:t, 0})
  end
end
