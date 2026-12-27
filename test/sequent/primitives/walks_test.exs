defmodule Sequent.Primitives.WalksTest do
  @moduledoc """
  The tables about library functions that go through a collection are on the list of trusted parts. Here each entry is compared
  with the real function. Then the statements are used, for functions that keep what they promise and for twins that do not.
  """
  use ExUnit.Case, async: true

  alias Sequent.Generate
  alias Sequent.Primitives.Walks
  alias Sequent.Program
  alias Sequent.Runner
  alias Sequent.Sweep
  alias Sequent.Test

  doctest Walks

  @moduletag :soundness

  @any {:form, :any}
  @list {:form, {:list, @any, false}}
  @boolean {:form, {:union, [{:form, {:literal, true}}, {:form, {:literal, false}}]}}

  # For each function of the table some random calls. What a given function returns is random as well, within its type.
  defp calls(program, {module, _, arity} = function, position, callbacks, count) do
    collection = if module == :lists, do: @list, else: {:form, {:union, [@list, {:form, :map}]}}

    types =
      for index <- 0..(arity - 1) do
        case List.keyfind(callbacks, index, 0) do
          {_, gets, returns} ->
            result = %{any: @any, boolean: @boolean, list: @list}[returns] || returns
            {:form, {:function, Enum.map(gets, fn _ -> {:form, :any} end), result}}

          nil ->
            if index == position, do: collection, else: @any
        end
      end

    {:ok, inputs} = Generate.values(program, types, seed: function, count: count)
    inputs
  end

  test "walking a proper collection fails only when a given function does" do
    program = Program.new()

    for {{module, name, _} = function, {position, callbacks}} <- Walks.all(),
        arguments <- calls(program, function, position, callbacks, 60) do
      outcome = Runner.run(fn -> apply(module, name, arguments) end)

      # What is left are those that want at least one element.
      if match?({:returned, _}, outcome) do
        :ok
      else
        assert {function, true} == {function, Enum.empty?(Enum.at(arguments, position))}
        assert name in [:last, :max, :min]
      end
    end
  end

  # What the function has to return is not said for all, so each of these is tried. Some calls fail, but by then the function
  # was called.
  @returned [true, [], 1, "a", {:cont, 0}, {:halt, 0}, {1, 0}, {[], 0}]
  @elements [{:element, 1}, {:element, 2}, {:element, 3}]

  test "library functions give what is said about them" do
    for {function, {collection, callbacks}} <- Walks.given(),
        {at, gets, _} <- callbacks,
        gets != [] do
      calls = Enum.flat_map(@returned, &noted(function, {collection, at}, callbacks, &1))
      assert {function, at, true} == {function, at, calls != []}

      for given <- calls,
          {:element, value} <- Enum.zip(gets, given),
          do: assert({function, value, true} == {function, value, value in @elements})
    end
  end

  # What one of the functions is called with.
  defp noted({module, name, arity} = function, {collection, at}, callbacks, returned) do
    me = self()

    arguments =
      for index <- 0..(arity - 1) do
        case List.keyfind(callbacks, index, 0) do
          _ when index == collection -> @elements
          {^index, gets, _} -> noting(gets, if(index == at, do: me), returned)
          nil -> other(function, index)
        end
      end

    Runner.run(fn -> apply(module, name, arguments) end)
    received([])
  end

  defp noting([], _, returned), do: fn -> returned end
  defp noting([_], to, returned), do: fn a -> note(to, [a], returned) end
  defp noting([_, _], to, returned), do: fn a, b -> note(to, [a, b], returned) end

  defp note(nil, _, returned), do: returned

  defp note(to, given, returned) do
    send(to, {:called, given})
    returned
  end

  defp received(calls) do
    receive do
      {:called, given} -> received([given | calls])
    after
      0 -> calls
    end
  end

  defp other({Enum, :into, 3}, _), do: []
  defp other({Enum, :map_every, 3}, _), do: 1
  defp other({Enum, :map_join, 3}, _), do: ","
  defp other({Enum, :min_max_by, 4}, 2), do: &</2
  defp other({Enum, :min_max_by, 4}, 3), do: fn -> 0 end
  defp other(_, _), do: 0

  # A test that is true for some elements and not for others, and does not depend on the run.
  defp some?(value), do: rem(:erlang.phash2(value), 2) == 0

  @lists [
    [],
    [1],
    [1, 2, 3],
    [3, 1, 2, 2, 1.0],
    ["a", nil, false, :a],
    [[1], [2, 3], []],
    Enum.to_list(1..40)
  ]
  @amounts [0, 1, 2, 5, 100, -1, -2]

  test "what comes out are the elements that are said to come out" do
    %{same: same, made: made, parted: parted, chosen: chosen} = Walks.results()

    for {function, position} <- same,
        list <- @lists,
        others <- amounts(function),
        result <- run(function, position, list, others),
        do:
          assert(
            {function, list, []} == {function, list, result -- (list ++ list)},
            inspect(result)
          )

    for {function, {how, position, at}} <- made, list <- @lists, how != :joined do
      wanted = %{
        each: Enum.map(list, &some?/1),
        kept: Enum.filter(list, &some?/1),
        left: Enum.reject(list, &some?/1)
      }

      [result] = run(function, position, list, %{at => &some?/1})

      wanted =
        if elem(function, 1) in [:take_while, :takewhile],
          do: Enum.take(wanted[how], length(result)),
          else: wanted[how]

      assert {function, list, wanted} == {function, list, result}
    end

    for {module, name, _} <- parted, list <- @lists do
      arguments = if module == Enum, do: [list, &some?/1], else: [&some?/1, list]

      assert {Enum.filter(list, &some?/1), Enum.reject(list, &some?/1)} ==
               apply(module, name, arguments)
    end

    for {function, {position, otherwise}} <- chosen,
        list <- @lists,
        others <- amounts(function) do
      others =
        case otherwise do
          {_, at} -> Map.put(others, at, elsewhere(otherwise))
          nil -> others
        end

      for result <- run(function, position, list, others) do
        assert {function, list, result, true} ==
                 {function, list, result,
                  Enum.any?(list, &(&1 === result)) or (otherwise != nil and result == :elsewhere)}
      end
    end
  end

  defp elsewhere({:argument, _}), do: :elsewhere
  defp elsewhere({:result, _}), do: fn -> :elsewhere end

  # The result in a list, or nothing if there is none. What is neither a list nor an amount is a function.
  defp run({module, name, arity}, position, list, others) do
    arguments =
      for index <- 0..(arity - 1),
          do: if(index == position, do: list, else: Map.fetch!(others, index))

    case Runner.run(fn -> apply(module, name, arguments) end) do
      {:returned, result} -> [result]
      _ -> []
    end
  end

  @orders [&<=/2, &>=/2]
  defp amounts({Enum, :slice, 2}), do: [%{1 => 0..1}, %{1 => 1..-1//1}]

  defp amounts({Enum, :slice, 3}),
    do: for(from <- @amounts, count <- [0, 1, 9], do: %{1 => from, 2 => count})

  defp amounts({:lists, :sublist, 3}),
    do: for(from <- [1, 2], count <- [0, 1, 9], do: %{1 => from, 2 => count})

  defp amounts({:lists, name, 2}) when name in [:nth, :nthtail],
    do: for(at <- 0..4, do: %{0 => at})

  defp amounts({Enum, :sort, 2}), do: for(order <- @orders ++ [:asc, :desc], do: %{1 => order})
  defp amounts({:lists, :sort, 2}), do: for(order <- @orders, do: %{0 => order})

  defp amounts({Enum, :sort_by, 3}),
    do: for(order <- @orders ++ [:asc, :desc], do: %{1 => &some?/1, 2 => order})

  defp amounts({Enum, name, 3}) when name in [:max, :min],
    do: for(order <- @orders, do: %{1 => order})

  defp amounts({Enum, name, 4}),
    do: for(order <- @orders, name in [:max_by, :min_by], do: %{1 => &some?/1, 2 => order})

  defp amounts({Enum, :find, 3}), do: [%{2 => &some?/1}]
  defp amounts({module, _, 1}) when module in [Enum, :lists], do: [%{}]
  defp amounts({:lists, _, 2}), do: [%{0 => &some?/1, 1 => 2}]

  defp amounts({_, name, _}) when name in [:dedup_by, :drop_while, :sort_by, :uniq_by],
    do: [%{1 => &some?/1}]

  defp amounts(_), do: for(amount <- @amounts, do: %{1 => amount})

  test "a value is handed from step to step, and the last one is the result" do
    for {{module, name, arity} = function, {collection, start, step, form}} <- Walks.folds(),
        list <- [[], [5], [5, 6, 7]] do
      me = self()

      own = fn element, before ->
        send(me, {:called, [element, before]})
        next = {before, element}

        %{
          all: next,
          second: {:mapped, next},
          halting: {if(element == 6, do: :halt, else: :cont), next}
        }[form]
      end

      arguments =
        for index <- 0..(arity - 1),
            do: %{collection => list, start => :start, step => own}[index]

      if start != nil or list != [] do
        result = apply(module, name, arguments)
        result = if form == :second, do: elem(result, 1), else: result
        calls = Enum.reverse(received([]))
        first = if start, do: :start, else: hd(list)

        # Each step gets what the one before has returned.
        last =
          Enum.reduce(calls, first, fn [element, before], expected ->
            assert before == expected
            {before, element}
          end)

        assert {function, list, last} == {function, list, result}
      end
    end
  end

  @tag :engine
  test "what is true about ordinary functions on lists is proved, and nothing about their twins is" do
    verdicts = verdicts(runs: 0)

    open = fn kind, claim, wanted ->
      for {{^kind, ^claim}, name, verdict} <- verdicts, verdict not in wanted, do: {name, verdict}
    end

    assert open.("true", :never_raises, [:proved]) == []
    assert open.("true", :keeps_spec, [:proved]) == []
    assert open.("raises", :never_raises, [:unknown, :proved_if]) == []
    assert open.("wrong", :keeps_spec, [:unknown]) == []

    counted = Enum.frequencies_by(verdicts, fn {{kind, _}, _, _} -> kind end)
    assert %{"true" => 90, "raises" => 46, "wrong" => 38} = counted

    # The twins are what their names say. A run shows it.
    run = verdicts(runs: 400)

    assert [] ==
             for(
               {{"raises", :never_raises}, name, verdict} when verdict != :refuted <- run,
               do: name
             )

    assert [] ==
             for(
               {{"wrong", :keeps_spec}, name, verdict} when verdict != :refuted <- run,
               do: name
             )

    assert [] == for({{"true", _}, name, verdict} when verdict != :proved <- run, do: name)
  end

  defp verdicts(opts) do
    program = Program.new(own: [Test.Walks])
    functions = Sweep.functions(program, [Test.Walks])
    {:ok, answers} = Sweep.run(program, functions, [jobs: 4] ++ opts)

    for %{claim: {claim, {_, name, _}}} = answer <- answers do
      [kind | _] = String.split("#{name}", "_", parts: 2)
      {{kind, claim}, name, answer.verdict}
    end
  end
end
