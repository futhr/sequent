defmodule Sequent.ModelsTest do
  use ExUnit.Case, async: true

  alias Sequent.Generate
  alias Sequent.Models
  alias Sequent.Program
  alias Sequent.Runner
  alias Sequent.Types.Form
  alias Sequent.Types.Member

  @moduletag :soundness

  # Elements, lists that end in something else, and things that are not lists at all.
  @lists [
    [],
    [1],
    [0, 1, -2, 1],
    [1.5, 1, 0.1, 0.2],
    [1, 1.0],
    [nil, false, true],
    [:a, "b", 3],
    [[1], [], [2, 3]],
    [[1], 2],
    [{1, 2}, {3, 4}],
    [1 | 2],
    [1, 2 | :end],
    [[1] | [2]],
    [1 | %{}],
    [1 | 1..2],
    [[1] | %{a: 1}],
    [1, 2 | %{b: 2}],
    %{},
    %{a: 1, b: 2},
    MapSet.new([1, 2]),
    1..3,
    1..0//1,
    nil,
    :a,
    "text",
    5
  ]
  @amounts [0, 1, 2, 7, -1, -3, 1.0, nil]
  @values [1, 1.0, nil, :a, [1], {1, 2}]

  defp functions(1) do
    [
      &is_integer/1,
      &(&1 != 1),
      &[&1],
      &[&1 | :end],
      & &1,
      fn x when is_integer(x) -> x > 0 end,
      fn _ -> raise "no" end,
      fn _ -> nil end,
      :not_a_function
    ]
  end

  defp functions(2) do
    [
      &[&1 | List.wrap(&2)],
      fn x, total -> {total, x} end,
      &+/2,
      fn _, _ -> raise "no" end,
      &elem/2
    ]
  end

  # The kind of each argument, where it is not a list followed by functions.
  @arguments %{
    all: [:list, :function],
    amount: [:list, :amount],
    fold: [:list, :start, :function_of_two],
    erlang_fold: [:function_of_two, :start, :list],
    value: [:list, :value],
    erlang_value: [:value, :list],
    lists: [:list, :list]
  }
  @kinds %{
    {:lists, :map, 2} => [:function, :list],
    {:lists, :member, 2} => :erlang_value,
    {:lists, :delete, 2} => :erlang_value,
    {:lists, :foldl, 3} => :erlang_fold,
    {:lists, :foldr, 3} => :erlang_fold,
    {:lists, :reverse, 2} => :lists,
    {:erlang, :++, 2} => :lists,
    {:erlang, :--, 2} => :lists,
    {List, :foldl, 3} => :fold,
    {List, :foldr, 3} => :fold,
    {Enum, :reduce, 3} => :fold,
    {Enum, :member?, 2} => :value,
    {Enum, :at, 2} => :amount,
    {Enum, :drop, 2} => :amount,
    {Enum, :take, 2} => :amount,
    {Enum, :split, 2} => :amount,
    {Enum, :concat, 2} => :lists,
    {Enum, :reverse, 2} => :lists,
    {Enum, :zip, 2} => :lists
  }

  defp inputs({_, _, 1}), do: Enum.map(@lists, &[&1])

  defp inputs(function) do
    kinds = with name when is_atom(name) <- Map.get(@kinds, function, :all), do: @arguments[name]

    List.foldr(kinds, [[]], fn kind, rest ->
      for value <- values(kind), more <- rest, do: [value | more]
    end)
  end

  defp values(:list), do: @lists
  defp values(:amount), do: @amounts
  defp values(:value), do: @values
  defp values(:start), do: [0, [], nil]
  defp values(:function), do: functions(1)
  defp values(:function_of_two), do: functions(2)

  test "what is said about a library function in addition to its `@spec` is true" do
    program = Program.new()
    scope = Form.scope(:new, nil)

    for {{module, name, _} = function, {types, result, _}} <- Models.signatures() do
      types = Enum.map(types, &{&1, scope})
      {:ok, inputs} = Generate.values(program, types, seed: function, count: 300)

      for arguments <- inputs do
        assert {:returned, value} = outcome(fn -> apply(module, name, arguments) end)
        assert Member.of?(program, value, {result, scope})
      end
    end
  end

  # What went wrong can have another name, because another function noticed it.
  defp outcome(fun) do
    case Runner.run(fun) do
      {:raised, _, _} -> :raised
      outcome -> outcome
    end
  end

  test "each model does what the real function does" do
    differences =
      for {{module, name, arity} = function, _} <- Models.all(),
          {model, model_name, ^arity} = Models.for(function),
          arguments <- inputs(function),
          real = outcome(fn -> apply(module, name, arguments) end),
          modelled = outcome(fn -> apply(model, model_name, arguments) end),
          real !== modelled,
          do: {function, arguments, real: real, model: modelled}

    assert differences == []
  end
end
