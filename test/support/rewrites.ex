defmodule Sequent.Test.Rewrites do
  @moduledoc """
  Loops and list code before and after somebody wrote them in another way, for the tests of `Sequent.Against`.

  Every function takes a list of integers. Helpers that only one version has are private to it, as they would be in practice.
  """

  # Name, before, now.
  @same [
    {:map_join, "xs |> Enum.map(&(&1 + 1)) |> Enum.join(\",\")",
     "Enum.map_join(xs, \",\", &(&1 + 1))"},
    {:map_join_bare, "xs |> Enum.map(&(&1 + 1)) |> Enum.join()", "Enum.map_join(xs, &(&1 + 1))"},
    {:into_map, "xs |> Enum.map(&{&1, 1}) |> Enum.into(%{})", "Map.new(xs, &{&1, 1})"},
    {:new_map, "xs |> Enum.map(&{&1, 1}) |> Map.new()", "Map.new(xs, &{&1, 1})"},
    {:for_map, "for x <- xs, into: %{}, do: {x, 1}", "Map.new(xs, fn x -> {x, 1} end)"},
    {:into_with, "Enum.into(xs, %{}, &{&1, 1})", "Map.new(xs, &{&1, 1})"},
    {:into_set, "xs |> Enum.map(&(&1 + 1)) |> MapSet.new()", "MapSet.new(xs, &(&1 + 1))"},
    {:for_each, "Enum.map(xs, fn x -> x * 2 end)", "for x <- xs, do: x * 2"},
    {:for_some, "xs |> Enum.filter(&(&1 > 1)) |> Enum.map(&(&1 * 2))",
     "for x <- xs, x > 1, do: x * 2"},
    {:reject, "Enum.filter(xs, &(not (&1 > 1)))", "Enum.reject(xs, &(&1 > 1))"},
    {:reject_turned, "Enum.filter(xs, &(&1 <= 1))", "Enum.reject(xs, &(&1 > 1))"},
    {:flat_map, "xs |> Enum.map(&[&1, 1]) |> Enum.concat()", "Enum.flat_map(xs, &[&1, 1])"},
    {:sum_by, "xs |> Enum.map(&(&1 * 2)) |> Enum.sum()", "Enum.sum_by(xs, &(&1 * 2))"},
    {:sum, "Enum.reduce(xs, 0, fn x, total -> total + x end)", "Enum.sum(xs)"},
    {:product, "Enum.reduce(xs, 1, &*/2)", "Enum.product(xs)"},
    {:count, "Enum.count(xs)", "length(xs)"},
    {:count_some, "xs |> Enum.filter(&(&1 > 1)) |> length()", "Enum.count(xs, &(&1 > 1))"},
    {:empty, "length(xs) == 0", "xs == []"},
    {:empty_asked, "Enum.empty?(xs)", "xs == []"},
    {:two_maps, "xs |> Enum.map(&(&1 + 1)) |> Enum.map(&(&1 * 2))",
     "Enum.map(xs, &((&1 + 1) * 2))"},
    {:filter_first, "xs |> Enum.map(&(&1 + 1)) |> Enum.filter(&(&1 > 2))",
     "xs |> Enum.filter(&(&1 > 1)) |> Enum.map(&(&1 + 1))"},
    {:reverse_onto, "Enum.reverse(xs) ++ [1]", "Enum.reverse(xs, [1])"},
    {:any_found, "Enum.find(xs, &(&1 > 1)) != nil", "Enum.any?(xs, &(&1 > 1))"},
    {:member, "Enum.any?(xs, &(&1 == 3))", "3 in xs"},
    {:first, "Enum.at(xs, 0)", "List.first(xs)"},
    {:own_map, "up(xs)", "Enum.map(xs, &(&1 + 1))",
     "defp up([]), do: []\n defp up([x | rest]), do: [x + 1 | up(rest)]"},
    {:own_filter, "keep(xs)", "Enum.filter(xs, &(&1 > 1))",
     "defp keep([]), do: []\n defp keep([x | rest]) when x > 1, do: [x | keep(rest)]\n defp keep([_ | rest]), do: keep(rest)"},
    {:own_all, "good?(xs)", "Enum.all?(xs, &(&1 > 1))",
     "defp good?([]), do: true\n defp good?([x | rest]), do: x > 1 and good?(rest)"},
    {:own_find, "seek(xs)", "Enum.find(xs, &(&1 > 1))",
     "defp seek([]), do: nil\n defp seek([x | _]) when x > 1, do: x\n defp seek([_ | rest]), do: seek(rest)"},
    {:own_flat, "twice(xs)", "Enum.flat_map(xs, &[&1, &1])",
     "defp twice([]), do: []\n defp twice([x | rest]), do: [x, x | twice(rest)]"}
  ]

  # The same too, but the proof would have to know what the loop has collected so far.
  @collecting [
    {:total, "total(xs, 0)", "Enum.sum(xs)",
     "defp total([], sum), do: sum\n defp total([x | rest], sum), do: total(rest, sum + x)"},
    {:map_backwards, "xs |> Enum.reduce([], fn x, all -> [x + 1 | all] end) |> Enum.reverse()",
     "Enum.map(xs, &(&1 + 1))"},
    {:map_at_the_end, "Enum.reduce(xs, [], fn x, all -> all ++ [x + 1] end)",
     "Enum.map(xs, &(&1 + 1))"},
    {:size, "size(xs, 0)", "length(xs)",
     "defp size([], n), do: n\n defp size([_ | rest], n), do: size(rest, n + 1)"},
    {:count_if, "Enum.reduce(xs, 0, fn x, n -> if x > 1, do: n + 1, else: n end)",
     "Enum.count(xs, &(&1 > 1))"},
    {:turned, "turned(xs, [])", "Enum.reverse(xs)",
     "defp turned([], all), do: all\n defp turned([x | rest], all), do: turned(rest, [x | all])"}
  ]

  # One small mistake each. The last ones need values or lengths that random lists hardly ever have.
  @different [
    {:b_joiner, "xs |> Enum.map(&(&1 + 1)) |> Enum.join(\",\")",
     "Enum.map_join(xs, \", \", &(&1 + 1))"},
    {:b_limit, "xs |> Enum.filter(&(&1 > 1)) |> Enum.map(&(&1 * 2))",
     "for x <- xs, x >= 1, do: x * 2"},
    {:b_moved, "xs |> Enum.map(&(&1 + 1)) |> Enum.filter(&(&1 > 2))",
     "xs |> Enum.filter(&(&1 > 2)) |> Enum.map(&(&1 + 1))"},
    {:b_start, "total(xs, 1)", "Enum.sum(xs)",
     "defp total([], sum), do: sum\n defp total([x | rest], sum), do: total(rest, sum + x)"},
    {:b_backwards, "Enum.reduce(xs, [], fn x, all -> [x + 1 | all] end)",
     "Enum.map(xs, &(&1 + 1))"},
    {:b_stops, "keep(xs)", "Enum.filter(xs, &(&1 > 1))",
     "defp keep([]), do: []\n defp keep([x | rest]) when x > 1, do: [x | keep(rest)]\n defp keep([_ | _]), do: []"},
    {:b_last_wins, "xs |> Enum.reverse() |> Map.new(&{rem(&1, 2), &1})",
     "Map.new(xs, &{rem(&1, 2), &1})"},
    {:b_rare_value, "Enum.map(xs, &if(&1 == 48_213, do: 0, else: &1))", "Enum.map(xs, & &1)"},
    {:b_rare_pair, "Enum.map(xs, & &1)", "pairs(xs)", "",
     "defp pairs([a, b | rest]) when a == b + 7_001, do: [b, a | rest]\n defp pairs([x | rest]), do: [x | pairs(rest)]\n defp pairs([]), do: []"}
  ]

  @doc "The names of the functions, by what has to come out."
  @spec names(:same | :collecting | :different) :: [atom()]
  def names(kind), do: for(row <- rows(kind), do: elem(row, 0))

  @doc "The source of a module with all of them, and one with the other version."
  @spec sources(module()) :: %{old: String.t(), new: String.t()}
  def sources(module) do
    rows = Enum.flat_map([:same, :collecting, :different], &rows/1)
    %{old: source(module, rows, 1, 3), new: source(module, rows, 2, 4)}
  end

  defp rows(:same), do: @same
  defp rows(:collecting), do: @collecting
  defp rows(:different), do: @different

  # Each function has a module of its own, so that helpers can have the same name.
  defp source(module, rows, body, helper) do
    Enum.map_join(rows, "\n", fn row ->
      helper = if tuple_size(row) > helper, do: elem(row, helper), else: ""
      name = elem(row, 0)

      """
      defmodule #{inspect(module)}.#{Macro.camelize("#{name}")} do
        @spec #{name}([integer()]) :: term()
        def #{name}(xs), do: #{elem(row, body)}
        #{helper}
      end
      """
    end)
  end
end
