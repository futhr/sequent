defmodule Sequent.CandidateTest do
  use ExUnit.Case, async: true

  alias Sequent.Candidate
  alias Sequent.Check
  alias Sequent.Engine
  alias Sequent.Engine.Session
  alias Sequent.Program
  alias Sequent.Report
  alias Sequent.State
  alias Sequent.Store
  alias Sequent.Sweep
  alias Sequent.Term
  alias Sequent.Test.FakeEngine
  alias Sequent.Test.Rare
  alias Sequent.Test.Versions
  alias Sequent.Types
  alias Sequent.Types.Member
  alias Sequent.Value

  @integer {:form, {:integer, nil, nil}}

  # Arguments of these types for which a condition holds.
  defp find(types, condition, opts \\ []) do
    {:ok, session} = Session.new(opts)
    program = Program.new()
    {values, state} = Enum.map_reduce(types, State.new(program), &Types.input(&2, &1))
    {condition, state} = condition.(state, values)
    arguments = Enum.zip(values, types)
    {found, session} = Candidate.find(session, state, arguments, condition, opts[:count] || 1)
    Session.stop(session)

    for values <- found, {value, type} <- Enum.zip(values, types) do
      assert Member.of?(program, value, type) == true
    end

    found
  end

  defp same(state, value, term) do
    {literal, state} = State.literal(state, term)
    {Value.same(value, literal), state}
  end

  @tag :engine
  test "a struct of the library that no program has is not an example" do
    laws = """
    defmodule Impossible do
      use Sequent
      law month(date :: Date.t()), do: date.month != 13
      law day(date :: Date.t()), do: not (date.month == 2 and date.day == 30)
      law hour(time :: Time.t()), do: time.hour != 24
      law both(moment :: NaiveDateTime.t()), do: moment.month != 13 and moment.second != 60
      law step(range :: Range.t()), do: range.step != 0
      law set(set :: MapSet.t(integer())), do: is_map(set.map)
      law inside(list :: [{:on, Date.t()}]), do: not match?([{:on, %{month: 13}} | _], list)
      law possible(date :: Date.t()), do: date.month != 12
    end
    """

    program = Versions.single(laws, own: [Impossible])
    {:ok, answers} = Check.run(program, [Impossible], jobs: 4)
    verdicts = for %{claim: {:law, {_, name, _}}} = answer <- answers, do: {name, answer.verdict}
    assert length(verdicts) == 8

    for {name, verdict} <- verdicts do
      expected =
        case name do
          :possible -> [:refuted]
          name when name in [:step, :set] -> [:proved]
          _ -> [:unknown]
        end

      assert {name, true} == {name, verdict in expected}
    end
  end

  describe "failures that are too rare for random arguments" do
    @describetag :engine

    setup do
      {:ok, answers} = Check.run(Program.new(own: [Rare]), [Rare], jobs: 4)
      %{answers: answers}
    end

    test "are found where the engine can name them", %{answers: answers} do
      by_name = Enum.group_by(answers, fn %{claim: {_, {_, name, _}}} -> "#{name}" end)

      for {"bad_" <> _ = name, answers} <- by_name do
        assert Enum.any?(answers, &(&1.verdict == :refuted)), name
        for %{verdict: :refuted} = answer <- answers, do: assert(answer.example.arguments != [])
      end

      assert Enum.count(by_name, fn {name, _} -> name =~ "bad_" end) == 13
    end

    test "nothing is said about a failure that the run did not confirm", %{answers: answers} do
      for {name, kind} <- [hidden_call: :never_raises, true_condition: :ensures] do
        assert %{verdict: verdict} = Enum.find(answers, &match?({^kind, {_, ^name, _}}, &1.claim))
        assert verdict in [:unknown, :proved]
      end
    end

    test "an open claim shows the case that was tried", %{answers: answers} do
      answer = Enum.find(answers, &match?({:never_raises, {_, :hidden_call, _}}, &1.claim))
      assert %{verdict: :unknown, stuck_at: [text], unknowns: [_ | _]} = answer
      program = Program.new(own: [Rare])
      say = fn how -> how.(program, answer) |> IO.iodata_to_binary() end

      assert say.(&Report.explain/2) =~ """
               The proof is stuck on a case such as
                 Sequent.Test.Rare.hidden_call(#{inspect(text)})
               The real code did not fail with it.
             """

      # In the short form it is left out here, because what the call returns matters more.
      refute say.(&Report.claim/2) =~ "stuck"
      understood = %{answer | unknowns: []}
      assert program |> Report.claim(understood) |> IO.iodata_to_binary() =~ "stuck on a case"

      assert %{"stuck_at" => _} =
               program |> Report.json(answer) |> IO.iodata_to_binary() |> JSON.decode!()
    end

    test "arguments for a condition that no random ones pass are counted", %{answers: answers} do
      for %{claim: {_, {_, :true_condition, _}}} = answer <- answers do
        assert %{tried: 20, returned: 20} = answer.runs
      end
    end
  end

  describe "an engine that makes things up" do
    # Every place can be reached, and every value is this one.
    defp inventing(value) do
      FakeEngine.script("""
      while read -r line; do
        case "$line" in
          *check-sat*) echo sat ;;
          *get-value*) echo "((x #{value}))" ;;
        esac
        case "$line" in
          *echo*) tag=${line#*\\"}; echo "\\"${tag%\\"*}\\"" ;;
        esac
      done
      """)
    end

    test "never causes `refuted`" do
      functions = for name <- [:fine_half, :fine_text], do: {:new, Rare, name, 1}

      # The last ones do not fit the `@spec`, or are no values at all.
      for value <- ["(I 7)", "(I (- 1))", "N", "(M 0)", "(A 77)", "(Q 1)", "((", ""] do
        program = Program.new(own: [Rare])
        opts = [path: inventing(value), jobs: 1]
        assert {:ok, answers} = Sweep.run(program, functions, opts)
        for answer <- answers, do: refute({value, answer.verdict} == {value, :refuted})
      end
    end
  end

  describe "values" do
    @describetag :engine

    test "can differ from each other" do
      found =
        find([@integer], &{Term.all([{:<, [Term.field(:i, hd(&2).term), 5]}]), &1}, count: 4)

      assert length(found) == 4 and Enum.uniq(found) == found
      assert Enum.all?(found, fn [n] -> n < 5 end)
    end

    test "end when there are no more" do
      small = {:form, {:integer, 1, 3}}

      assert [@integer, small]
             |> find(fn s, [a, b] -> {Value.same(a, b), s} end, count: 9)
             |> Enum.sort() ==
               [[1, 1], [2, 2], [3, 3]]
    end

    test "are made up where the question says nothing" do
      types = [@integer, {:form, {:list, @integer, true}}, {:form, :atom}]
      assert [[12, [_ | _], atom]] = find(types, fn s, [n | _] -> same(s, n, 12) end)
      assert is_atom(atom)
    end

    test "of all kinds come back" do
      any = {:form, :any}
      kinds = [0, -7, "", "text", 1.5, nil, true, :atom, [], [1, "a" | :b], {}, {1, {2}}, %{}]
      maps = [%{"c" => nil, a: %{b: [1]}}, %URI{host: "a"}, 1..2]

      for term <- kinds ++ maps do
        assert [any] |> find(fn s, [x] -> same(s, x, term) end) |> List.last() == [term]
      end
    end

    test "end in an ordinary way first, where nothing says how a list ends" do
      condition = fn state, [list] -> {Value.is(:C, list), state} end
      assert [[[_ | _] = list] | _] = find([{:form, :any}], condition)
      refute List.improper?(list)
    end

    test "are not made where a map would contain itself" do
      condition = fn state, [map] ->
        {key, state} = State.literal(state, :self)
        {present, value, state} = State.lookup(state, map, key)
        {Term.all([Value.is(:M, map), present, Value.same(value, map)]), state}
      end

      assert find([{:form, :any}], condition) == []
    end
  end

  test "values are kept, and the engine is not asked again" do
    path = Path.join(System.tmp_dir!(), "candidate-#{System.unique_integer([:positive])}")
    store = Store.open(path)
    question = "(declare-const a Int)\n(check-sat)\n"
    more = &Enum.reject(["a"], fn text -> is_map_key(&1, text) end)

    {:ok, session} = Session.new(store: store, path: inventing("5"))
    assert {{:ok, %{"a" => 5}} = values, _} = Engine.values(session, question, more)
    {:ok, session} = Session.new(store: store, path: "/nowhere/cvc5")
    assert {^values, _} = Engine.values(session, question, more)
  end
end
