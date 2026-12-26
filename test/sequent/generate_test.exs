defmodule Sequent.GenerateTest do
  use ExUnit.Case, async: true
  doctest Sequent.Generate

  alias Sequent.Generate
  alias Sequent.Program
  alias Sequent.Test.Theory
  alias Sequent.Types.Form
  alias Sequent.Types.Member

  @types [
    :any,
    :atom,
    :float,
    :pid,
    :reference,
    :tuple,
    :map,
    :struct,
    {:integer, nil, nil},
    {:integer, 1, nil},
    {:integer, nil, -1},
    {:integer, 3, 5},
    {:bits, 0, 8},
    {:bits, 0, 1},
    {:bits, 16, 0},
    {:bits, 3, 5},
    {:list, {:form, {:integer, 0, 9}}, true},
    {:function, [{:form, :any}, {:form, :any}], {:form, :atom}},
    {:map, [{:a, {:form, :atom}, :required}, {:b, {:form, :float}, :optional}], []},
    {:map, [], [{{:form, {:bits, 0, 8}}, {:form, {:integer, 0, nil}}}]},
    {:union,
     [{:form, {:literal, :ok}}, {:form, {:tuple, [{:form, {:literal, :error}}, {:form, :any}]}}]}
  ]

  setup do
    %{program: Program.new()}
  end

  test "every value has its type", %{program: program} do
    for form <- @types do
      {:ok, values} = Generate.values(program, [{:form, form}], count: 200)
      wrong = for [value] <- values, Member.of?(program, value, {:form, form}) != true, do: value
      assert wrong == [], inspect(form)
    end
  end

  test "the same seed gives the same values, and leaves the random numbers of the process alone",
       %{program: program} do
    make = fn seed ->
      Generate.values(
        program,
        [{:form, {:union, for(form <- @types -- [:reference, :pid], do: {:form, form})}}],
        seed: seed
      )
    end

    :rand.seed(:exsss, 1)
    expected = :rand.uniform()
    :rand.seed(:exsss, 1)
    assert make.(:a) == make.(:a)
    assert make.(:a) != make.(:b)
    assert :rand.uniform() == expected
  end

  test "a type that refers to itself ends", %{program: program} do
    scope = Form.scope(:new, Macro)
    {:ok, values} = Generate.values(program, [{{:user_type, 0, :t, []}, scope}], count: 300)
    assert Enum.any?(values, fn [value] -> is_tuple(value) end)
  end

  test "a type ends when none of its values is without parts" do
    program = Program.new(own: [Theory])
    [{[expression], _, _}] = Program.signatures(program, {:new, Theory, :value, 1})
    type = {expression, Form.scope(:new, Theory)}

    {:ok, values} = Generate.values(program, [type], count: 300)
    assert length(values) == 300
    assert Enum.any?(values, &match?([{:sum, {:sum, _, _}, _}], &1))
    assert Enum.max(for value <- values, do: :erts_debug.flat_size(value)) < 5_000
  end

  test "a type that is not understood has no values", %{program: program} do
    hidden = {:form, {:partly, {:type, 0, :hidden, []}, {:form, :any}, {:form, :none}}}
    assert Generate.values(program, [hidden]) == {:error, :no_generator}
    # As one of several alternatives it is left out.
    assert {:ok, values} =
             Generate.values(program, [{:form, {:union, [hidden, {:form, {:literal, :none}}]}}])

    assert Enum.uniq(values) == [[:none]]
  end

  test "dates are real dates", %{program: program} do
    type = fn module ->
      {{:remote_type, 0, [{:atom, 0, module}, {:atom, 0, :t}, []]}, Form.scope(:new, nil)}
    end

    {:ok, values} =
      Generate.values(program, Enum.map([Date, Time, NaiveDateTime, DateTime], type), count: 100)

    for [date, time, naive, date_time] <- values do
      assert {:ok, _} = Date.new(date.year, date.month, date.day)
      assert {:ok, _} = Time.new(time.hour, time.minute, time.second)

      assert NaiveDateTime.new!(NaiveDateTime.to_date(naive), NaiveDateTime.to_time(naive)) ==
               naive

      assert date_time.time_zone == "Etc/UTC"
    end
  end

  test "numbers next to a literal in the code are tried", %{program: program} do
    # The body of `Integer.digits/2` compares with numbers; here a function with a clear limit is used.
    literals = %{
      integers: [4711],
      atoms: [:rare],
      binaries: ["key"],
      others: [4711, :rare, "key"]
    }

    types = [{:form, {:integer, nil, nil}}, {:form, :atom}, {:form, {:bits, 0, 8}}]
    {:ok, values} = Generate.values(program, types, literals: literals)
    [integers, atoms, binaries] = values |> Enum.zip_with(& &1)
    assert Enum.all?([4710, 4711, 4712], &(&1 in integers))
    assert :rare in atoms
    assert "key" in binaries
  end

  test "literals are found, and names are not", %{program: program} do
    found = Generate.literals(program, {:new, Integer, :parse, 2})
    assert 36 in found.integers
    assert :error in found.atoms
    refute :erlang in found.atoms
    refute :binary in found.atoms
  end

  test "what is printed gives the same value back" do
    values = [
      [1, 2.5, nil, "a\n", <<255>>, <<5::3>>],
      {:ok, [a: 1]},
      %{"a" => 1, b: {1}},
      [1 | 2],
      [1, 2 | :x],
      1..3,
      5..1//-2,
      ~D[2024-02-29],
      ~U[2024-02-29 10:00:00.123Z],
      MapSet.new([1, 2]),
      %URI{path: "a"},
      &String.length/1,
      %{__struct__: :not_a_module}
    ]

    for value <- values do
      assert {:ok, source} = Generate.source(value), inspect(value)
      assert {^value, _} = Code.eval_string(source), source
    end

    {:ok, source} = Generate.source(Generate.constant(2, [:a]))
    assert {function, _} = Code.eval_string(source)
    assert function.(1, 2) == [:a]
    assert Generate.source([self()]) == {:ok, "[self()]"}
  end

  test "a smaller input still fails, and still has its type", %{program: program} do
    types = [
      {:form, {:integer, 5, nil}},
      {:form, {:bits, 0, 8}},
      {:form, {:list, {:form, {:tuple, [{:form, :atom}, {:form, {:integer, 0, nil}}]}}, true}}
    ]

    fails? = fn [n, text, pairs] ->
      n >= 5 and byte_size(text) > 2 and Enum.any?(pairs, fn {_, m} -> m > 3 end)
    end

    start = [900, "a longer text", [{:a, 1}, {:b, 77}, {:c, 100}]]
    assert [5, <<_::binary-size(3)>>, [{_, 4}]] = Generate.shrink(program, types, start, fails?)
  end
end
