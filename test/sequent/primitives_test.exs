defmodule Sequent.PrimitivesTest do
  use ExUnit.Case, async: true

  alias Sequent.Primitives
  alias Sequent.Program
  alias Sequent.State
  alias Sequent.Test.Concrete
  alias Sequent.Test.World

  @moduletag :soundness

  @values [
    0,
    1,
    -1,
    2,
    7,
    -7,
    256,
    1.0,
    0.0,
    -0.0,
    2.5,
    nil,
    true,
    false,
    :a,
    :error,
    "",
    "a",
    "ab",
    "12",
    "é",
    <<255>>,
    [],
    [1],
    [2, 1],
    [1, 2, 3],
    [1.0, 1],
    [nil],
    [:a, :a],
    [1 | 2],
    [[1], [2]],
    [[1] | 3],
    [{:a, 1}, {:b, 2}],
    [a: nil, a: 2],
    [{1}, 5],
    {},
    {1},
    {:a, 1},
    {1, 2, 3},
    %{},
    %{a: 1},
    %{a: nil, b: 2},
    %{1 => 2},
    %{1.0 => 2},
    %{"a" => 1},
    1..3,
    1..7//3,
    3..-1//-2,
    3..1//1,
    MapSet.new([1, :a, 1.0]),
    MapSet.new(),
    %MapSet{map: :a}
  ]

  @modules [
    :erlang,
    :lists,
    :maps,
    :sets,
    :binary,
    Access,
    Enum,
    Integer,
    Kernel,
    Keyword,
    List,
    Map,
    MapSet,
    Range,
    String,
    String.Chars,
    Tuple
  ]

  # Every function of these modules is tried, so a new model is tested without being named here.
  test "every model says what the real function does, or leaves it open" do
    state = State.new(Program.new(), repeatable: true)

    functions =
      for module <- @modules,
          {name, arity} <- module.module_info(:exports),
          arity in 1..3,
          do: {module, name, arity}

    results =
      functions
      |> Task.async_stream(&compare(state, &1), timeout: :infinity)
      |> Enum.flat_map(fn {:ok, results} -> results end)

    assert for({:wrong, text} <- results, do: text) |> Enum.take(10) == []

    models = results |> Enum.map(&elem(&1, 1)) |> Enum.uniq()
    assert length(models) >= 100
    # Without this, a model that leaves everything open would pass.
    assert Enum.count(results, &match?({:exact, _}, &1)) > length(results) / 4
  end

  defp compare(state, {_, _, arity} = function) do
    arguments = arguments(arity)

    if arguments |> Enum.take_every(7) |> Enum.any?(&(read(state, function, &1) != nil)),
      do: Enum.map(arguments, &compare(state, function, &1)),
      else: []
  end

  defp compare(state, {module, name, _} = function, arguments) do
    {real, _} = World.watch(fn -> apply(module, name, arguments) end)

    case read(state, function, arguments) do
      {:known, ^real, _} ->
        {:exact, function}

      {:known, other, _} ->
        {:wrong,
         "#{inspect(function)} #{inspect(arguments)}: the VM gives #{inspect(real)}, read as #{inspect(other)}"}

      _ ->
        {:open, function}
    end
  end

  defp read(state, function, arguments) do
    {values, state} = Enum.map_reduce(arguments, state, &Concrete.hidden(&2, &1))

    case Primitives.call(state, function, values) do
      {value, state} -> Concrete.run(state, value)
      _ -> nil
    end
  end

  defp arguments(1), do: for(a <- @values, do: [a])
  defp arguments(2), do: for(a <- @values, b <- @values, do: [a, b])

  # All of them would be a hundred thousand. These are spread, and the same in every run.
  defp arguments(3) do
    values = List.to_tuple(@values)

    for n <- 1..1500,
        do: for(place <- 1..3, do: elem(values, :erlang.phash2({n, place}, tuple_size(values))))
  end
end
