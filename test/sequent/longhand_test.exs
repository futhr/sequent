defmodule Sequent.LonghandTest do
  use ExUnit.Case, async: true
  doctest Sequent.Longhand

  alias Sequent.Generate
  alias Sequent.Longhand
  alias Sequent.Program
  alias Sequent.Runner

  @moduletag :soundness

  # Lists, what looks like one, everything else that can be enumerated, and things that cannot.
  @all [
    [],
    [1],
    [0, 1, -2, 1],
    [3, 1, 3, 2],
    [1.5, 1, 0.1, 0.2],
    [1, 1.0, 0.0, -0.0],
    [nil, false, true],
    [:a, "b", 3],
    [[1], [], [2, 3]],
    [{1, 2}, {3, 4}, {1, 5}],
    [{1.0, 2}, {1, 3}],
    [1 | 2],
    [1, 2 | :end],
    [{1, 2} | 3],
    %{},
    %{a: 1, b: 2},
    MapSet.new([1, 2]),
    %URI{path: "a"},
    1..3,
    1..0//1,
    ~D[2024-02-28],
    nil,
    :a,
    "text",
    5
  ]
  @seconds %{
    at: [0, 1, 2, -1, -9, 1.0, nil],
    concat: @all,
    reverse: @all,
    into: [
      [],
      [1],
      %{},
      %{a: 1, z: 2},
      %{1 => 0},
      MapSet.new(),
      MapSet.new([1]),
      "",
      "a",
      1..2,
      nil,
      :a
    ],
    joiner: ["", ",", <<255>>, nil, :a, 1, [","]]
  }

  defp functions do
    [
      &is_integer/1,
      &(&1 != 1),
      &[&1],
      &[&1, [&1]],
      &[&1 | :end],
      &{&1, 1},
      &{rem(&1, 2), &1},
      & &1,
      &%{a: &1},
      &(1..&1),
      &(&1 / 2),
      &(&1 * 1.1),
      &Integer.to_string/1,
      &Kernel.<>(&1, "x"),
      fn x when is_integer(x) -> x > 0 end,
      fn _ -> raise "no" end,
      fn _ -> throw(:no) end,
      fn _ -> nil end,
      fn -> 1 end,
      &+/2,
      :not_a_function
    ]
  end

  # The same ones in each run. Half of them hold numbers only, so that sums and comparisons do not just fail.
  defp random do
    program = Program.new()
    numbers = {:form, {:list, {:form, {:union, [form(:integer), form(:float)]}}, false}}
    anything = {:form, {:list, form(:any), false}}

    for type <- [numbers, anything],
        {:ok, rows} = Generate.values(program, [type], count: 40, seed: 11),
        [list] <- rows,
        do: list
  end

  defp form(:integer), do: {:form, {:integer, nil, nil}}
  defp form(simple), do: {:form, simple}

  defp inputs({_, _, 1}), do: Enum.map(@all ++ random(), &[&1])

  defp inputs({_, name, 2}) when is_map_key(@seconds, name),
    do: for(all <- @all ++ random(), second <- @seconds[name], do: [all, second])

  defp inputs({_, :into, 3}), do: with_functions(@seconds.into)
  defp inputs({_, :map_join, 3}), do: with_functions(@seconds.joiner)

  defp inputs({_, _, 2}),
    do: for(all <- @all ++ random(), function <- functions(), do: [all, function])

  # Elixir warns each time that something is put into a list that is not empty.
  defp with_functions(seconds) do
    for all <- @all ++ random(),
        second <- seconds,
        function <- functions(),
        second != [1] or function == (&is_integer/1),
        do: [all, second, function]
  end

  # What went wrong can have another name, because another function noticed it.
  defp outcome(fun) do
    case Runner.run(fun) do
      {:raised, _, _} -> :raised
      outcome -> outcome
    end
  end

  defp compared do
    for {{module, name, arity} = function, _} <- Longhand.all(),
        {long, long_name, ^arity} = Longhand.for(function),
        arguments <- inputs(function) do
      real = outcome(fn -> apply(module, name, arguments) end)
      {function, arguments, real, outcome(fn -> apply(long, long_name, arguments) end)}
    end
  end

  test "each long form does what the short form does" do
    # Elixir warns about some of the strange arguments, more than a thousand times.
    {compared, _} = ExUnit.CaptureIO.with_io(:stderr, &compared/0)

    assert for({_, _, real, long} = difference <- compared, real !== long, do: difference) == []

    # Each of them says something, and none is only compared where it fails.
    for {function, _} <- Longhand.all(),
        do:
          assert(
            Enum.count(compared, &match?({^function, _, {:returned, _}, _}, &1)) > 8,
            inspect(function)
          )
  end
end
