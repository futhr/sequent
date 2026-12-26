defmodule Sequent.FactsTest do
  use ExUnit.Case, async: true

  alias Sequent.Engine
  alias Sequent.Facts
  alias Sequent.Facts.Search
  alias Sequent.Laws
  alias Sequent.Program
  alias Sequent.Test.Theory
  alias Sequent.Test.Versions

  @moduletag :engine
  @moduletag :soundness

  # No law is run here, so that only the reasoning stands between a false law and `proved`.
  setup_all do
    program = Program.new(own: [Theory])
    goals = Laws.goals(program, [Theory])
    {:ok, %{answers: answers}} = Laws.run(program, goals, jobs: 4, runs: 0)

    %{
      answers: for(%{claim: {_, {_, name, _}}} = answer <- answers, do: {"#{name}", answer}),
      goals: for([%{claim: {_, {_, name, _}}} = goal] <- goals, into: %{}, do: {name, goal})
    }
  end

  defp verdicts(answers, start) do
    for {name, answer} <- answers, String.starts_with?(name, start), do: {name, answer.verdict}
  end

  defp prove(goal) do
    program = Program.new(own: [Theory])

    {:ok, [result]} =
      Engine.map([goal], [jobs: 1], fn goal, session ->
        Facts.prove(program, goal, session)
      end)

    result
  end

  test "no false law is proved", %{answers: answers} do
    found = verdicts(answers, "false_")
    assert length(found) >= 12
    assert [] == for({_, verdict} = law when verdict in [:proved, :refuted] <- found, do: law)
  end

  # Nothing was run here, so it is not known that this is wrong. The answer has to say what it takes for granted.
  test "a general `@spec` is not believed for the types at hand", %{answers: answers} do
    for {name, function} <- [
          {"false_total_padded", :padded},
          {"false_total_wrapped", :wrapped}
        ] do
      assert {_, %{verdict: :proved_if, assumptions: [assumption]}} =
               List.keyfind(answers, name, 0)

      assert {:spec_for, {Theory, ^function, _}, [{_, _}]} = assumption
      assert Sequent.Message.assumption(assumption) =~ "with integer() in place of"
    end
  end

  test "a `@spec` that was seen to fail is never taken for granted", %{goals: goals} do
    program = Program.new(own: [Theory])
    claims = [[goals.true_counted], [goals.leans_on_wrong_spec]]
    {:ok, %{answers: [proved, open]}} = Laws.run(program, claims, jobs: 1)

    assert proved.verdict == :proved
    assert %{verdict: :unknown, kind: :refuted_assumption} = open
    assert open.detail == [{:spec, {Theory, :doubled, 1}}]
  end

  test "every true law is", %{answers: answers} do
    found = verdicts(answers, "true_")
    assert length(found) >= 7
    assert [] == for({_, verdict} = law when verdict != :proved <- found, do: law)
  end

  test "an equation that holds for all inputs that were tried is found, and not believed",
       context do
    goal = context.goals.false_late_twice
    program = Program.new(own: [Theory])
    [late] = Facts.subjects(program, goal)
    zero = {:literal, 0}
    function = late.function
    %{first: found} = Search.equations(program, [late], nil)
    assert Enum.any?(found, &match?({^zero, {^function, [{:var, _, 0}]}, _}, &1))

    assert {:open, _} = prove(goal)
  end

  test "a claim leans on whatever the facts that it uses lean on", context do
    proofs =
      for name <- [:true_turn_twice, :true_turn_joined, :true_turn_keeps_size] do
        {:proved, _, state} = prove(context.goals[name])
        state
      end

    assert Enum.count(proofs, &(Facts.used(&1) != [])) >= 2

    for state <- proofs do
      for %{state: leaned} <- Facts.used(state) do
        assert MapSet.subset?(leaned.ends, state.ends)
        assert MapSet.subset?(leaned.trusted, state.trusted)
        assert MapSet.subset?(leaned.walks, state.walks)
        assert leaned.equations.ensured -- state.equations.ensured == []
      end
    end
  end

  test "the same facts are found and used each time", context do
    goal = context.goals.true_turn_twice

    used = fn ->
      {:proved, way, state} = prove(goal)
      {way, for(fact <- Facts.used(state), do: fact.goal.clauses)}
    end

    assert used.() == used.()
  end

  # Two random numbers are hardly ever the same, so it looks as if the author of a page did not matter.
  test "what holds only as long as two numbers differ is not taken for an equation" do
    alias Sequent.Test.Claims.Access
    program = Program.new(own: [Access])

    [goal] =
      for [%{claim: {_, {_, :true_own_votes_do_not_count, _}}} = goal] <-
            Laws.goals(program, [Access]),
          do: goal

    [approvals] = Facts.subjects(program, goal)
    %{first: first, later: later} = Search.equations(program, [approvals], nil)

    refute Enum.any?(first ++ later, fn {a, b, _} ->
             match?(
               {{f, [votes, {:var, _, one}]}, {f, [votes, {:var, _, other}]}} when one != other,
               {a, b}
             )
           end)
  end

  test "functions of the library take part, for the lists that a claim is about" do
    alias Sequent.Test.Claims.Money
    program = Program.new(own: [Money])

    [goal] =
      for [%{claim: {_, {_, :true_balance_adds_up, _}}} = goal] <- Laws.goals(program, [Money]),
          do: goal

    subjects = Facts.subjects(program, goal)

    assert [{_, Money, :balance, 1}, {_, :erlang, :++, 2}] =
             for(subject <- subjects, do: subject.function)

    append = {:new, :erlang, :++, 2}
    balance = {:new, Money, :balance, 1}
    %{first: first} = Search.equations(program, subjects, nil)

    assert Enum.any?(first, fn {a, b, _} ->
             match?(
               {{^balance, [{^append, [x, y]}]}, {:+, [{^balance, [x]}, {^balance, [y]}]}},
               {a, b}
             )
           end)
  end

  # The search adds up what it believes to be integers.
  test "a function that breaks its own `@spec` does not end the search" do
    code = """
    defmodule Sequent.FactsTest.Broken do
      use Sequent
      @spec last([integer()]) :: integer()
      def last([]), do: nil
      def last([x]), do: x
      def last([_ | rest]), do: last(rest)
      @spec final([integer()]) :: integer()
      def final([]), do: nil
      def final([x | rest]), do: if(rest == [], do: x, else: final(rest))
      law same(x :: [integer()]), do: last(x) === final(x)
    end
    """

    [binary] = Versions.compile(code)
    {:module, _} = :code.load_binary(__MODULE__.Broken, ~c"broken.ex", binary)
    program = Program.new(new: [binary])
    [[goal]] = Laws.goals(program, [__MODULE__.Broken])
    %{first: first} = Search.equations(program, Facts.subjects(program, goal), nil)
    assert Enum.any?(first, &match?({{_, [{:var, _, 0}]}, {_, [{:var, _, 0}]}, _}, &1))
  end
end
