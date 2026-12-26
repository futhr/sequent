defmodule Sequent.LawsTest do
  use ExUnit.Case, async: true

  alias Sequent.Engine
  alias Sequent.Eval.Call
  alias Sequent.Problem
  alias Sequent.Program
  alias Sequent.State
  alias Sequent.Term
  alias Sequent.Test.Laws
  alias Sequent.Test.World
  alias Sequent.Value

  @moduletag :soundness

  @values [
    0,
    1,
    -1,
    3,
    7,
    -7,
    60,
    1.0,
    0.0,
    -0.0,
    0.1,
    0.2,
    1.0e300,
    nil,
    true,
    false,
    :a,
    :b,
    "",
    "a",
    "b",
    "ab",
    "abc",
    "xyz",
    "ŉ",
    <<1::3>>,
    [],
    [1],
    [nil],
    [:a, 1],
    [1 | 2],
    [1, 2, 3, 4, 5],
    [a: 1],
    {},
    {1},
    {1, 2},
    {:ok, 1},
    {:ok, nil},
    %{},
    %{a: 1},
    %{a: nil},
    %{"a" => 1},
    %{b: 2, a: 3},
    %Laws.Point{},
    %{__struct__: 1},
    1..3,
    :fail,
    :"|)(assert false)|",
    [1.0],
    %{a: 1.0},
    &String.length/1
  ]

  # An attribute cannot hold these.
  defp values do
    [
      :erlang.list_to_pid(~c"<0.0.0>"),
      :erlang.list_to_ref(~c"#Ref<0.1.2.3>"),
      :erlang.list_to_port(~c"#Port<0.1>") | @values
    ]
  end

  setup_all do
    laws = for {name, 2} <- Laws.__info__(:functions), do: name

    %{
      sure: Enum.filter(laws, &named?(&1, "sure_")),
      returning: Enum.filter(laws, &named?(&1, "returning_")),
      traps: Enum.filter(laws, &named?(&1, "trap_"))
    }
  end

  defp named?(law, prefix), do: law |> Atom.to_string() |> String.starts_with?(prefix)

  test "every law is on the right side", %{sure: sure, traps: traps} do
    for law <- sure, x <- values(), y <- values() do
      assert holds?(law, x, y), "#{law} is wrong for #{inspect(x)} and #{inspect(y)}"
    end

    for law <- traps, Laws.zeros_left_out?() or not named?(law, "trap_zero_") do
      assert Enum.any?(for(x <- values(), y <- values(), do: {x, y}), fn {x, y} ->
               not holds?(law, x, y)
             end),
             "no value breaks #{law}"
    end
  end

  defp holds?(law, x, y) do
    apply(Laws, law, [x, y]) == true
  rescue
    _ -> false
  catch
    _, _ -> false
  end

  test "sure laws are proved and traps are not", %{sure: sure, traps: traps} = context do
    program = Program.new(unread: [World])
    traps = context.returning ++ traps

    {:ok, answers} =
      Engine.map(sure ++ traps, [], fn law, session ->
        {answer, session} = Engine.prove(session, question(program, law).text)
        {{law, answer}, session}
      end)

    proved = for {law, :proved} <- answers, do: law
    assert proved -- sure == [], "claims that are wrong were proved"
    assert sure -- proved == []
    assert for({law, {:rejected, _} = answer} <- answers, do: {law, answer}) == []
  end

  test "a law about the outside world holds if the world answers", %{returning: returning} do
    program = Program.new(unread: [World])

    {:ok, answers} =
      Engine.map(returning, [], fn law, session ->
        {returns, value, state} = read(program, law)
        Engine.prove(session, Problem.holds(state, Term.any([Term.negate(returns), value])).text)
      end)

    assert answers == Enum.map(returning, fn _ -> :proved end)
    assert returning != []
  end

  defp question(program, law) do
    {returns, value, state} = read(program, law)
    Problem.holds(state, Term.all([returns, value]))
  end

  defp read(program, law) do
    state = State.new(program)
    {x, state} = State.fresh(state, :V)
    {y, state} = State.fresh(state, :V)
    {result, state} = Call.read(state, {:new, Laws, law, 2}, [Value.new(x), Value.new(y)])
    {yes, state} = State.literal(state, true)
    {Term.negate(state.raised), Value.same(result, yes), state}
  end
end
