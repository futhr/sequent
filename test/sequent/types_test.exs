defmodule Sequent.TypesTest do
  use ExUnit.Case, async: true
  doctest Sequent.Types.Form
  doctest Sequent.Types.Generic
  doctest Sequent.Types.Member

  alias Sequent.Engine.Session
  alias Sequent.Generate
  alias Sequent.Problem
  alias Sequent.Program
  alias Sequent.State
  alias Sequent.Term
  alias Sequent.Test.Versions
  alias Sequent.Types
  alias Sequent.Types.Form
  alias Sequent.Types.Member
  alias Sequent.Value

  @source """
  defmodule TypesPoint do
    defstruct x: 0, y: 0
    @type t :: %__MODULE__{x: integer, y: integer}
    @opaque hidden :: integer
    @type hidden_too :: hidden
  end

  defmodule TypesExample do
    @type id :: pos_integer | nil
    @type pair(a) :: {a, a}
    @type tree :: :leaf | {:node, tree, integer, tree}
    @spec t1() :: integer
    def t1, do: 1
    @spec t2() :: id
    def t2, do: 1
    @spec t3() :: pair(atom)
    def t3, do: {:a, :b}
    @spec t4() :: [integer]
    def t4, do: []
    @spec t5() :: %{name: binary, age: 0..150}
    def t5, do: %{name: "", age: 1}
    @spec t6() :: TypesPoint.t()
    def t6, do: struct(TypesPoint)
    @spec t7() :: {:ok, String.t()} | {:error, atom}
    def t7, do: {:error, :a}
    @spec t8() :: tree
    def t8, do: :leaf
    @spec t9() :: a when a: float | boolean
    def t9, do: 1.5
    @spec t10() :: %{optional(atom) => integer}
    def t10, do: %{}
    @spec t11() :: TypesPoint.hidden()
    def t11, do: 1
    @spec t12() :: (integer -> integer)
    def t12, do: & &1
    @spec t13() :: nonempty_list(atom)
    def t13, do: [:a]
    @spec t14() :: struct
    def t14, do: struct(TypesPoint)
    @spec t15() :: keyword
    def t15, do: []
    @spec t16() :: -5..-1 | <<_::_*8>>
    def t16, do: -1
    @spec t17() :: TypesPoint.hidden_too()
    def t17, do: 1
  end
  """

  # For each type: values that belong to it, and values that do not.
  @values %{
    t1: {[1, -3], [1.0, nil, "1"]},
    t2: {[1, nil], [0, -1, :a]},
    t3: {[{:a, :b}, {nil, true}], [{:a}, {:a, 1}, {:a, :b, :c}, [:a, :b]]},
    t4: {[[], [1], [1, 2, 3]], [[nil], [1, :a], [1 | 2], 1, {}]},
    t5:
      {[%{name: "a", age: 0}, %{name: "", age: 150, more: 1}],
       [%{name: "a"}, %{name: "a", age: 151}, %{name: :a, age: 1}, []]},
    t6:
      {[%{__struct__: TypesPoint, x: 1, y: 2}],
       [%{x: 1, y: 2}, %{__struct__: TypesPoint, x: nil, y: 2}, %{__struct__: Other, x: 1, y: 2}]},
    t7: {[{:ok, "a"}, {:error, :a}], [{:ok, nil}, {:error, "a"}, :ok, {:ok, "a", 1}]},
    t8:
      {[:leaf, {:node, :leaf, 1, {:node, :leaf, 2, :leaf}}],
       [:lea, {:node, :leaf, nil, :leaf}, {:node, :leaf, 1}]},
    t9: {[1.5, true], [1, nil]},
    t10: {[%{}, %{a: 1}], [1, nil]},
    t12: {[], [1, nil]},
    t13: {[[:a], [:a, nil]], [[], [1]]},
    t14: {[%{__struct__: TypesPoint, x: 1, y: 2}], [%{x: 1}, %{__struct__: 1}, nil]},
    t15: {[[], [a: 1]], [1, %{}]},
    t16: {[-5, -1, "", "abc"], [-6, 0, nil]},
    # Behind an alias in its own module, an opaque type is not hidden.
    t17: {[1], [nil]}
  }

  # The last parts of these types are not understood, so they can never be claimed for a result.
  @not_checkable [:t10, :t11, :t15]

  setup_all do
    {:ok, session} = Session.new()
    %{program: Versions.single(@source), session: session}
  end

  defp type(program, name) do
    [{[], type, bounds}] = Program.signatures(program, {:new, TypesExample, name, 0})
    {type, Form.scope(:new, TypesExample, bounds)}
  end

  defp closed?(session, state, claim) do
    {outcome, _} = Session.ask(session, Problem.holds(state, claim).text)
    outcome == :closed
  end

  test "an assumption is true for every value of the type, and mostly false for others", %{
    program: program,
    session: session
  } do
    for {name, {good, bad}} <- @values do
      type = type(program, name)

      for value <- good do
        {value, state} = State.literal(State.new(program), value)
        {condition, state} = Types.assume(state, type, value)

        # If the assumption could be shown to be false, then everything could be proved about this value.
        refute closed?(session, state, Term.negate(condition)),
               "#{name}: #{inspect(value.known)} is excluded"

        assert closed?(session, state, condition) or name in [:t9],
               "#{name}: #{inspect(value.known)} is not included"
      end

      for value <- bad do
        {value, state} = State.literal(State.new(program), value)
        {condition, state} = Types.assume(state, type, value)

        assert closed?(session, state, Term.negate(condition)),
               "#{name}: #{inspect(value.known)} is included"
      end
    end
  end

  @functions [:t12]
  test "every value that is made up for a type fits the assumption", %{
    program: program,
    session: session
  } do
    for name <- Map.keys(@values) -- @functions do
      type = type(program, name)
      {:ok, inputs} = Generate.values(program, [type], count: 25, seed: name)

      for [value] <- inputs do
        {read, state} = State.literal(State.new(program), value)
        {condition, state} = Types.assume(state, type, read)

        refute {name, value, closed?(session, state, Term.negate(condition))} ==
                 {name, value, true}
      end
    end
  end

  # A type that did not come from a `@spec` is a form from the start.
  @forms %{
    t1: {:integer, nil, nil},
    t2: {:union, [{:form, {:integer, 1, nil}}, {:form, {:literal, nil}}]},
    t3: {:tuple, [{:form, :atom}, {:form, :atom}]},
    t4: {:list, {:form, {:integer, nil, nil}}, false},
    t13: {:list, {:form, :atom}, true}
  }

  test "a type from another source gives the same questions and the same answers", %{
    program: program,
    session: session
  } do
    for {name, form} <- @forms,
        {good, bad} = @values[name],
        {values, fits?} <- [{good, true}, {bad, false}],
        value <- values do
      [written, given] =
        for type <- [type(program, name), {:form, form}] do
          {read, state} = State.literal(State.new(program), value)
          {condition, unchecked, state} = Types.require(state, type, read)

          {unchecked, IO.iodata_to_binary(Problem.holds(state, condition).text),
           closed?(session, state, condition)}
        end

      assert {name, value, given} == {name, value, written}
      assert {[], _, ^fits?} = given
    end
  end

  test "a goal holds only for values of the type", %{program: program, session: session} do
    for {name, {good, bad}} <- @values, name not in @not_checkable do
      type = type(program, name)

      for {values, expected} <- [{good, true}, {bad, false}], value <- values do
        {value, state} = State.literal(State.new(program), value)

        {condition, unchecked, state} = Types.require(state, type, value)

        assert closed?(session, state, condition) == expected,
               "#{name} for #{inspect(value.known)}"

        assert unchecked == []
      end
    end
  end

  test "the engine and the check of real values agree", %{program: program} do
    for {name, {good, bad}} <- @values, name not in @not_checkable do
      for value <- good,
          do:
            assert(
              Member.of?(program, value, type(program, name)) == true,
              "#{name}: #{inspect(value)}"
            )

      for value <- bad,
          do:
            assert(
              Member.of?(program, value, type(program, name)) == false,
              "#{name}: #{inspect(value)}"
            )
    end

    assert Member.of?(program, 1, type(program, :t11)) == :unknown
  end

  test "what is not understood is named, and never claimed", %{program: program} do
    for name <- @not_checkable do
      type = type(program, name)
      {value, state} = State.fresh(State.new(program), :V)
      assert {_, [part], _} = Types.require(state, type, Value.new(value))
      assert is_tuple(part)
    end
  end

  test "a part that is not understood does not spoil the rest", %{program: program} do
    # Only the first case of `:ok | hidden` can be checked, and that is enough here.
    type = {:form, {:union, [{:form, {:literal, :ok}}, type(program, :t11)]}}
    {ok, state} = State.literal(State.new(program), :ok)
    {one, state} = State.literal(state, 1)
    assert {true, [], _} = Types.require(state, type, ok)
    assert {false, [_], _} = Types.require(state, type, one)
  end

  test "an input can be anything its type allows", %{program: program, session: session} do
    type = type(program, :t4)
    {list, state} = Types.input(State.new(program), type)
    assert {:list_of, _} = list.known

    # The type of the elements is said when the list is taken apart, at any depth.
    {third, state} =
      Enum.reduce(1..3, {list, state}, fn _, {list, state} ->
        {_, tail, state} = Sequent.Eval.Pattern.take_apart(state, list)
        {tail, state}
      end)

    {fourth, _, state} = Sequent.Eval.Pattern.take_apart(state, third)

    assert closed?(
             session,
             state,
             Term.any([Term.negate(Value.is(:C, third)), Value.is(:I, fourth)])
           )

    refute closed?(session, state, Value.is(:C, third))
    refute closed?(session, state, Value.is(:N, list))
    refute closed?(session, state, false)

    assert {condition, [], state} = Types.require(state, type, list)
    assert closed?(session, state, condition)
  end

  test "a type lies inside another only if all of its values do", %{program: program} do
    any = {:form, :any}
    int = &{:form, {:integer, &1, &2}}
    lit = &{:form, {:literal, &1}}

    types = [
      any,
      {:form, :atom},
      lit.(:a),
      lit.(3),
      lit.([]),
      int.(nil, nil),
      int.(0, nil),
      int.(nil, 0),
      int.(0, 9),
      int.(3, 5),
      {:form, {:bits, 0, 8}},
      {:form, {:bits, 0, 1}},
      {:form, {:bits, 16, 0}},
      {:form, {:bits, 3, 5}},
      {:form, {:list, int.(0, 9), false}},
      {:form, {:list, int.(0, nil), true}},
      {:form, {:tuple, [int.(3, 5), any]}},
      {:form, {:tuple, [int.(nil, nil), any]}},
      {:form, :tuple},
      {:form, :map},
      {:form, :struct},
      {:form, {:map, [{:a, int.(0, 9), :required}], []}},
      {:form, {:map, [{:a, int.(0, nil), :optional}], []}},
      {:form, {:map, [{:b, any, :required}], []}},
      {:form, {:map, [], [{{:form, :atom}, any}]}},
      {:form, {:function, [{:form, :any}], nil}},
      {:form, {:function, nil, nil}},
      {:form, {:union, [lit.(:a), int.(0, 9)]}},
      {:form, {:union, [{:form, :atom}, int.(nil, nil), {:form, {:bits, 0, 8}}]}},
      {:form, {:partly, {:type, 0, :hidden, []}, {:form, :tuple}, {:form, {:tuple, [any]}}}}
    ]

    samples =
      for type <- types, into: %{} do
        {:ok, values} = Generate.values(program, [type], count: 150)
        {type, Enum.map(values, &hd/1)}
      end

    inside =
      for small <- types, large <- types, Form.within?(program, small, large) do
        wrong = Enum.reject(samples[small], &(Member.of?(program, &1, large) == true))
        assert wrong == [], inspect({small, large, Enum.take(wrong, 3)})
        {small, large}
      end

    # Apart from the cases that are left out on purpose, what is not claimed has a value that shows why.
    for small <- types,
        large <- types,
        {small, large} not in inside,
        not left_out?(small),
        not left_out?(large) do
      assert Enum.any?(samples[small], &(Member.of?(program, &1, large) != true)),
             inspect({small, large})
    end
  end

  test "a function has the type of another if it takes at least as much and gives at most as much",
       %{program: program} do
    fun = &{:form, {:function, &1, &2}}
    integer = {:form, {:integer, nil, nil}}
    digit = {:form, {:integer, 0, 9}}
    inside? = &Form.within?(program, &1, &2)

    assert inside?.(fun.([integer], digit), fun.([digit], integer))
    refute inside?.(fun.([digit], digit), fun.([integer], integer))
    refute inside?.(fun.([integer], integer), fun.([digit], digit))
    refute inside?.(fun.([integer], integer), fun.([integer, integer], integer))

    assert inside?.(fun.([digit], integer), fun.(nil, nil))
    assert inside?.(fun.([digit], digit), fun.(nil, integer))
    refute inside?.(fun.(nil, nil), fun.([digit], nil))
    refute inside?.(fun.([digit], nil), fun.([digit], integer))

    # A function that is given another one: what is wanted turns around twice.
    assert inside?.(fun.([fun.([digit], integer)], digit), fun.([fun.([integer], digit)], digit))
    refute inside?.(fun.([fun.([integer], digit)], digit), fun.([fun.([digit], integer)], digit))
  end

  # Random structs have no field `:a`, random maps have only the named fields, and no value shows that a type is not
  # understood.
  defp left_out?({:form, form}),
    do: form == :struct or match?({:partly, _, _, _}, form) or match?({:map, _, _}, form)
end
