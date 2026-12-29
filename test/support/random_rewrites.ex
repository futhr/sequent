defmodule Sequent.Test.RandomRewrites do
  @moduledoc """
  Writes the random pipelines of `Sequent.Test.RandomPipelines` once more, with one step said in another way.

  `Enum.map(fun)` becomes a comprehension, `Enum.filter(test) |> length()` becomes `Enum.count(test)`, and so on. Half of the functions get
  a small mistake as well: a number that is off by one, a `>` that became a `>=`, or two steps in the wrong order. A few of the
  other ways to say it are wrong for some lists too, as they are when people do this.
  """

  alias Sequent.Test.RandomPipelines

  @doc "The code of a module, before and after."
  @spec modules(module(), integer(), pos_integer()) :: %{old: String.t(), new: String.t()}
  def modules(name, seed, count) do
    old = RandomPipelines.module(name, seed, count)
    :rand.seed(:exsss, {seed, 5, 7})
    new = old |> String.split("\n") |> Enum.map_join("\n", &line/1)
    %{old: old, new: new}
  end

  defp line("  def pipe_" <> _ = line) do
    [head, body] = String.split(line, "do: ", parts: 2)
    [list | steps] = steps(body)
    steps = if steps == [], do: steps, else: List.update_at(steps, place(steps), &other/1)
    steps = if uniform(2) == 1, do: mistake(steps), else: steps
    head <> "do: " <> Enum.join([list | steps], " |> ")
  end

  defp line(line), do: line

  # A step can have a pipe of its own, inside of its brackets.
  defp steps(body) do
    body
    |> String.split(" |> ")
    |> Enum.chunk_while(
      "",
      fn part, open ->
        step = if open == "", do: part, else: open <> " |> " <> part
        if depth(step) == 0, do: {:cont, step, ""}, else: {:cont, step}
      end,
      fn "" -> {:cont, ""} end
    )
  end

  defp depth(code), do: count_of(code, "(") - count_of(code, ")")
  defp count_of(code, bracket), do: length(String.split(code, bracket)) - 1

  # Most steps have no other form here, so one that has is looked for.
  defp place(steps) do
    known = for {step, at} <- Enum.with_index(steps), ways(step) != [], do: at
    if known == [], do: 0, else: pick(known)
  end

  defp other(step) do
    case ways(step) do
      [] -> step
      ways -> pick(ways)
    end
  end

  defp ways(step) do
    Enum.find_value(forms(), Map.get(plain(), step, []), fn {form, ways} ->
      case Regex.run(form, step) do
        [_ | found] -> ways.(found)
        nil -> nil
      end
    end)
  end

  defp forms do
    [
      {~r/^Enum\.map\(fn n -> (.*) end\)$/, fn [value] -> map(value) end},
      {~r/^Enum\.filter\(fn n -> (.*) end\)$/, fn [test] -> filter(test) end},
      {~r/^Enum\.reject\(fn n -> (.*) end\)$/, fn [test] -> reject(test) end},
      {~r/^Enum\.count\(fn n -> (.*) end\)$/, fn [test] -> count(test) end},
      {~r/^Enum\.find\(fn n -> (.*) end\)$/, fn [test] -> find(test) end},
      {~r/^Enum\.(sum|product)_by\((.*)\)$/,
       fn [name, f] -> ["Enum.map(#{f}) |> Enum.#{name}()"] end},
      {~r/^Enum\.flat_map\((.*)\)$/, fn [f] -> ["Enum.map(#{f}) |> Enum.concat()"] end},
      {~r/^Enum\.at\((.*)\)$/, fn [at] -> ["Enum.drop(#{at}) |> List.first()"] end},
      {~r/^Enum\.map_join\((.*?), (.*)\)$/,
       fn [by, f] -> ["Enum.map(#{f}) |> Enum.join(#{by})"] end}
    ]
  end

  defp plain do
    %{
      "Enum.sum()" => [
        "Enum.reduce(0, fn n, all -> n + all end)",
        "Enum.reduce(0, &+/2)",
        "Enum.reduce(&+/2)",
        "then(&for(n <- &1, reduce: 0, do: (all -> all + n)))"
      ],
      "Enum.product()" => ["Enum.reduce(1, fn n, all -> all * n end)"],
      "Enum.concat()" => ["Enum.flat_map(& &1)", "Enum.reduce([], &(&2 ++ &1))"],
      "Enum.reverse()" => ["Enum.reverse([])", "Enum.reduce([], &[&1 | &2])"],
      "Enum.uniq()" => ["Enum.uniq_by(& &1)", "Enum.dedup()"],
      "Map.new()" => [
        "Enum.into(%{})",
        "Enum.reduce(%{}, fn {a, b}, all -> Map.put(all, a, b) end)"
      ],
      "List.first()" => ["Enum.at(0)", "hd()"],
      "List.last()" => ["Enum.reverse() |> List.first()", "Enum.at(-1)"]
    }
  end

  defp map(value) do
    [
      "then(&for(n <- &1, do: #{value}))",
      "Enum.flat_map(fn n -> [#{value}] end)",
      "Enum.reduce([], fn n, all -> [#{value} | all] end) |> Enum.reverse()",
      "Enum.map(& &1) |> Enum.map(fn n -> #{value} end)",
      "Enum.reverse() |> Enum.map(fn n -> #{value} end) |> Enum.reverse()"
    ]
  end

  defp filter(test) do
    [
      "then(&for(n <- &1, #{test}, do: n))",
      "Enum.reject(fn n -> not (#{test}) end)",
      "Enum.flat_map(fn n -> if(#{test}, do: [n], else: []) end)",
      "Enum.split_with(fn n -> #{test} end) |> elem(0)",
      "Enum.take_while(fn n -> #{test} end)"
    ]
  end

  defp reject(test) do
    [
      "Enum.filter(fn n -> not (#{test}) end)",
      "then(&for(n <- &1, !(#{test}), do: n))",
      "Enum.split_with(fn n -> #{test} end) |> elem(1)"
    ]
  end

  defp count(test) do
    [
      "Enum.filter(fn n -> #{test} end) |> length()",
      "Enum.reduce(0, fn n, all -> if(#{test}, do: all + 1, else: all) end)",
      "Enum.sum_by(fn n -> if(#{test}, do: 1, else: 0) end)"
    ]
  end

  defp find(test) do
    [
      "Enum.filter(fn n -> #{test} end) |> List.first()",
      "Enum.find_value(fn n -> if(#{test}, do: n) end)",
      "Enum.find(nil, fn n -> #{test} end)"
    ]
  end

  defp mistake(steps) do
    case uniform(4) do
      1 -> swapped(steps)
      2 -> List.delete_at(steps, uniform(length(steps)) - 1)
      _ -> List.update_at(steps, uniform(length(steps)) - 1, &slip/1)
    end
  end

  defp swapped([one, two | rest]), do: [two, one | rest]
  defp swapped(steps), do: steps

  defp slip(step) do
    pick([
      Regex.replace(
        ~r/(?<![&\/])\b\d\b/,
        step,
        fn number -> "#{String.to_integer(number) + 1}" end,
        global: false
      ),
      String.replace(step, " > ", " >= ", global: false),
      String.replace(step, " + ", " - ", global: false)
    ])
  end

  defp pick(list), do: Enum.at(list, uniform(length(list)) - 1)
  defp uniform(n), do: :rand.uniform(n)
end
