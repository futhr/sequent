defmodule Sequent.ModelsTest do
  use ExUnit.Case, async: true

  alias Sequent.Models
  alias Sequent.Runner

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
    {:lists, :filter, 2} => [:function, :list],
    {Enum, :find, 3} => [:list, :value, :function],
    {Enum, :find_value, 3} => [:list, :value, :function],
    {:lists, :member, 2} => :erlang_value,
    {:lists, :delete, 2} => :erlang_value,
    {:lists, :foldl, 3} => :erlang_fold,
    {:lists, :foldr, 3} => :erlang_fold,
    {:lists, :reverse, 2} => :lists,
    {:erlang, :++, 2} => :lists,
    {:erlang, :--, 2} => :lists,
    {List, :foldl, 3} => :fold,
    {List, :foldr, 3} => :fold,
    {Enum, :reduce, 2} => [:list, :function_of_two],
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

  # What went wrong can have another name, because another function noticed it.
  defp outcome(fun) do
    case Runner.run(fun) do
      {:raised, _, _} -> :raised
      outcome -> outcome
    end
  end

  test "reduce/2 preserves calls before failure, including when a tail is improper" do
    for list <- [[], [1], [1, 2, 3], [1 | :end], [1, 2 | :end]], stop <- [2, :never] do
      assert trace_reduce(&Enum.reduce/2, list, stop) ==
               trace_reduce(&Models.reduce/2, list, stop)
    end
  end

  defp trace_reduce(reduce, list, stop) do
    tag = make_ref()

    step = fn next, acc ->
      send(self(), {tag, next, acc})
      if next == stop, do: raise("stop")
      {next, acc}
    end

    result =
      try do
        {:ok, reduce.(list, step)}
      rescue
        exception -> {:error, exception.__struct__}
      end

    {:messages, messages} = Process.info(self(), :messages)
    {result, for({^tag, item, acc} <- messages, do: {item, acc})}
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
