defmodule Sequent.StdlibSpecsTest do
  @moduledoc """
  The `@spec`s of the standard library are on the list of trusted parts. This runs the real functions and checks what they
  return against their `@spec`s. It also checks the generator and the value checker against real types.
  """
  use ExUnit.Case, async: true

  alias Sequent.Generate
  alias Sequent.Library
  alias Sequent.Primitives.Lists
  alias Sequent.Program
  alias Sequent.Runner
  alias Sequent.Types.Form
  alias Sequent.Types.Member

  @count 60

  setup_all do
    program = Program.new()

    functions =
      for module <- Library.trusted_specs(),
          {name, arity} <- Program.exports(program, :new, module),
          Library.trusted_spec?({module, name, arity}) and
            Library.purity({module, name, arity}) == :pure,
          Program.signatures(program, {:new, module, name, arity}) != [],
          do: {:new, module, name, arity}

    %{program: program, functions: functions}
  end

  # The functions are split into parts that run at the same time.
  for part <- 0..3 do
    test "library functions return what their @spec says, part #{part}", %{
      program: program,
      functions: functions
    } do
      results =
        functions
        |> Enum.drop(unquote(part))
        |> Enum.take_every(4)
        |> Enum.map(&check(program, &1))

      wrong = for {_, [first | _]} <- results, do: first
      assert wrong == [], Enum.map_join(wrong, "\n", &inspect/1)
      assert results |> Enum.map(&elem(&1, 0)) |> Enum.sum() > 1_000
    end
  end

  # Random arguments seldom have a shape that nobody thought of when the `@spec` was written. These all do.
  for part <- 0..3 do
    test "they also do for odd arguments that fit the @spec, part #{part}", %{
      program: program,
      functions: functions
    } do
      results =
        for {side, module, name, arity} = function <-
              functions |> Enum.drop(unquote(part)) |> Enum.take_every(4),
            {types, result, bounds} <- Program.signatures(program, function),
            scope = Form.scope(side, module, bounds),
            arguments <- odd(program, Enum.map(types, &{&1, scope}), {module, name, arity}),
            not except?({module, name, arity}, arguments),
            {:returned, value} <- [
              Runner.run(fn -> quietly(module, name, arguments) end, reductions: 100_000)
            ],
            do:
              kept?(program, value, {result, scope}) ||
                {{module, name, arity}, arguments, value}

      wrong = results |> Enum.reject(&(&1 == true)) |> Enum.uniq_by(&elem(&1, 0))
      assert wrong == [], Enum.map_join(wrong, "\n", &inspect(&1, structs: false))
      assert length(results) > 10_000
    end
  end

  # Two sources: the table of the evaluator, and the real functions on random collections.
  test "walking a proper collection fails only when the given function does", %{program: program} do
    for {{module, name, arity}, {position, callback, returns}} <- Lists.walks() do
      list = {:form, {:list, {:form, :any}, false}}
      boolean = {:form, {:union, [{:form, {:literal, true}}, {:form, {:literal, false}}]}}
      result = %{any: {:form, :any}, boolean: boolean, list: list}[returns]
      collection = if module == Enum, do: {:form, {:union, [list, {:form, :map}]}}, else: list

      types =
        for index <- 0..(arity - 1) do
          cond do
            index == position -> collection
            index == callback -> {:form, {:function, 1, result}}
            true -> {:form, :any}
          end
        end

      {:ok, inputs} = Generate.values(program, types, seed: {:walks, name}, count: 60)

      for arguments <- inputs do
        outcome = Runner.run(fn -> apply(module, name, arguments) end)
        assert match?({:returned, _}, outcome), inspect({module, name, arguments, outcome})
      end
    end
  end

  # How many calls returned, and those whose result does not fit.
  defp check(program, {side, module, name, arity} = function) do
    literals = Generate.literals(program, function)

    returned =
      for {_, result, bounds} = signature <- Program.signatures(program, function),
          options = [seed: function, count: @count, literals: literals],
          {:ok, inputs} <- [Generate.arguments(program, {side, module}, signature, options)],
          arguments <- inputs,
          {:returned, value} <- [
            Runner.run(fn -> quietly(module, name, arguments) end, reductions: 200_000)
          ],
          do:
            {{module, name, arity}, arguments, value, {result, Form.scope(side, module, bounds)}}

    {length(returned),
     for(
       {mfa, arguments, value, type} <- returned,
       Member.of?(program, value, type) == false,
       do: {mfa, arguments, value}
     )}
  end

  # Improper lists, `-0.0`, texts that are no texts, structs that nobody could have made with a function, and functions
  # that give any of these.
  defp pool do
    [0, 1, 2, -1, 3.0, -0.0, :a, :asc, nil, true, "", "ab", "é", <<255>>, <<1::3>>] ++
      [[], [1], [2, 1], [1 | 2], [1, 2 | 3], [[1 | 2]], [[1], [2 | 3]], [nil], [-0.0, 0.0]] ++
      [[{:a, 1}], [{:a, 1} | 2], [{:a, [1 | 2]}], [{1, 2}, {3, 4}], [%{a: 1}]] ++
      [["a", "b"], ["a" | "b"], [?a | "b"], {}, {1}, {1, 2}, {:a, [1 | 2]}] ++
      [%{}, %{a: 1}, %{a: [1 | 2]}, %{1 => 1.0}, %{[1 | 2] => 1}, %{__struct__: :nope}] ++
      [1..3, 1..-1//1, 0..2, -2..-1, 5..1//-2, MapSet.new([1, 2]), MapSet.new([[1 | 2]])] ++
      [%{__struct__: Range, first: :a, last: 2, step: 1}, %{__struct__: MapSet, map: :a}] ++
      [%{__struct__: Range, first: 1.0, last: 4, step: 1}, URI.parse("http://a/b")] ++
      [fn _ -> true end, fn _ -> nil end, fn x -> x end, fn _ -> [1 | 2] end, fn -> 1 end] ++
      [fn _, _ -> true end, fn x, _ -> x end, fn x, y -> {[x], y} end, fn x -> {x, x} end] ++
      [fn x, _ -> {:cont, x} end, fn x, _ -> {:halt, x} end]
  end

  # Whether an improper list is an `Enumerable.t()` is left open for code of a project. The library has to be better than that.
  defp kept?(program, value, type) do
    case Member.of?(program, value, type) do
      :unknown -> not (is_list(value) and Form.enumerable?(program, type))
      answer -> answer
    end
  end

  defp except?(function, arguments) do
    case Library.except(function) do
      {position, value} -> Enum.at(arguments, position) === value
      nil -> false
    end
  end

  # All combinations of the arguments that certainly fit, or some thousand of them.
  defp odd(program, types, function) do
    list? = fn type -> Library.whole_lists?(function) and Form.enumerable?(program, type) end

    choices =
      for type <- types,
          do:
            Enum.filter(
              pool(),
              &(Member.of?(program, &1, type) == true or (is_list(&1) and list?.(type)))
            )

    if Enum.product(Enum.map(choices, &length/1)) <= 3_000 do
      Enum.reduce(Enum.reverse(choices), [[]], fn choice, rest ->
        for value <- choice, arguments <- rest, do: [value | arguments]
      end)
    else
      :rand.seed(:exsss, {:erlang.phash2(function), 1, 1})
      for _ <- 1..3_000, do: Enum.map(choices, &Enum.random/1)
    end
  end

  # Some functions warn about deprecated arguments.
  defp quietly(module, name, arguments) do
    {:ok, silent} = StringIO.open("")
    Process.group_leader(self(), silent)
    apply(module, name, arguments)
  end
end
