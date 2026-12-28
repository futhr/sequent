defmodule Sequent.Test.RandomPipelines do
  @moduledoc """
  Writes random functions that send a list through some functions of `Enum`, and that promise something about the result.

      @spec pipe_3([non_neg_integer()], integer()) :: [pos_integer()]
      def pipe_3(list, y), do: list |> Enum.reject(&(&1 == y)) |> Enum.map(&(&1 + 1)) |> Enum.sort()

  Each step fits the one before, so the code looks like something that a person has written. The numbers in it are small and close to
  the limits of the types. So most of the promises that are false are nearly true. The same seed gives the same code.
  """

  # This writes code. The branches are the rows of a table.
  # credo:disable-for-this-file Credo.Check.Refactor.CyclomaticComplexity
  # credo:disable-for-this-file Credo.Check.Warning.UnsafeToAtom

  @doc "The code of a module with `pipe_1/2` to `pipe_n/2`."
  @spec module(module(), integer(), pos_integer()) :: String.t()
  def module(name, seed, count) do
    :rand.seed(:exsss, {seed, 2, 3})
    functions = for number <- 1..count, do: function(number)
    "defmodule #{inspect(name)} do\n" <> Enum.join(functions, "\n") <> "end\n"
  end

  defp function(number) do
    {element, kind} =
      pick([{int(), :int}, {int(), :int}, {int(), :int}, {"{#{int()}, #{int()}}", :pair}])

    {kind, steps} = steps({:list, kind}, uniform(4), [])
    {kind, steps} = if uniform(3) == 1, do: {kind, steps}, else: last(kind, steps)
    body = Enum.join(["list" | Enum.reverse(steps)], " |> ")

    """
      @spec pipe_#{number}([#{element}#{if uniform(5) == 1, do: ", ..."}], integer()) :: #{type(kind)}
      def pipe_#{number}(list, y), do: #{body} |> kept(y)
    """
    |> String.replace(
      " |> kept(y)",
      if(uniform(6) == 1, do: " |> then(&if(y > 3, do: &1, else: &1))", else: "")
    )
  end

  defp int, do: pick(~w[integer() integer() non_neg_integer() pos_integer() 0..9 -3..3])

  # -- Steps from a list to a list ---------------------------------------------------------------

  defp steps(kind, 0, done), do: {kind, done}

  defp steps(kind, left, done) do
    {next, code} = step(kind)
    steps(next, left - 1, [code | done])
  end

  defp step({:list, :int} = same) do
    case uniform(20) do
      1 -> {same, "Enum.map(#{mapper()})"}
      2 -> {same, "Enum.map(#{mapper()})"}
      3 -> {same, "Enum.filter(#{test()})"}
      4 -> {same, "Enum.filter(#{test()})"}
      5 -> {same, "Enum.reject(#{test()})"}
      6 -> {same, "Enum.#{pick(~w[take_while drop_while])}(#{test()})"}
      7 -> {same, "Enum.#{pick(~w[sort uniq reverse dedup])}()"}
      8 -> {same, "Enum.sort_by(#{mapper()}#{pick(["", ", :desc", ", &>=/2"])})"}
      9 -> {same, "Enum.#{pick(~w[take drop take_every])}(#{number()})"}
      10 -> {same, "Enum.slice(#{number()}, #{pick([0, 1, 2])})"}
      11 -> {same, "Enum.concat([#{number()}, #{number()}])"}
      12 -> {same, "Enum.flat_map(#{joined()})"}
      13 -> {same, "then(&for(n <- &1, #{inside(test())}, do: #{inside(mapper())}))"}
      14 -> {{:list, :pair}, "Enum.map(&{&1, #{value()}})"}
      15 -> {{:list, :pair}, "Enum.with_index(#{pick(["", "1", "-1", "y"])})"}
      16 -> {{:list, {:list, :int}}, "Enum.chunk_every(#{pick([1, 2, 3, 2, "y"])})"}
      17 -> {same, "then(fn _ -> Enum.take([y, y + 1, -y], y) end)"}
      18 -> {same, "then(fn _ -> Enum.sort_by([y, -y], &{abs(&1), &1}) end)"}
      19 -> {same, "then(fn _ -> Enum.map_reduce([y,-y], 2, &{&1-&2, &2+1}) |> elem(0) end)"}
      20 -> {same, "then(fn _ -> Enum.sort([y, #{number()}]) end)"}
    end
  end

  defp step({:list, :pair} = same) do
    case uniform(9) do
      1 ->
        {{:list, :int}, "Enum.map(&elem(&1, #{pick([0, 1])}))"}

      2 ->
        {{:list, :int},
         "Enum.map(fn {a, b} -> #{pick(["a + b", "a - b", "max(a, b)", "div(a, b)", "b"])} end)"}

      3 ->
        {same, "Enum.filter(fn {n, _} -> #{inside(test())} end)"}

      4 ->
        {same, "Enum.reject(fn {_, n} -> #{inside(test())} end)"}

      5 ->
        {same, "Enum.map(fn {a, b} -> {b, a} end)"}

      6 ->
        {same, "Enum.sort_by(&elem(&1, #{pick([0, 1])}))"}

      7 ->
        {same, "Enum.uniq_by(&elem(&1, #{pick([0, 1])}))"}

      8 ->
        {{:list, :int}, "then(&for({n, m} <- &1, m > #{number()}, do: n))"}

      9 ->
        {{:list, :int}, "Enum.flat_map(&Tuple.to_list/1)"}
    end
  end

  defp step({:list, {:list, :int}} = same) do
    case uniform(5) do
      1 ->
        {{:list, :int},
         "Enum.map(&#{pick(["length", "hd", "Enum.sum", "Enum.max", "List.last"])}(&1))"}

      2 ->
        {{:list, :int}, "Enum.concat()"}

      3 ->
        {same, "Enum.reject(&(&1 == []))"}

      4 ->
        {same, "Enum.map(&Enum.filter(&1, #{test()}))"}

      5 ->
        {{:list, :int}, "Enum.flat_map(& &1)"}
    end
  end

  # -- What a list becomes in the end ------------------------------------------------------------

  defp last({:list, :int}, done) do
    {kind, code} =
      case uniform(20) do
        1 ->
          {:int, "Enum.sum()"}

        2 ->
          {:int, "Enum.sum_by(#{mapper()})"}

        3 ->
          {:int, "Enum.product()"}

        4 ->
          {:int, "Enum.#{pick(~w[max min])}()"}

        5 ->
          {:int, "Enum.#{pick(~w[max min])}(fn -> #{number()} end)"}

        6 ->
          {:int, "Enum.#{pick(~w[max_by min_by])}(#{mapper()})"}

        7 ->
          {:maybe, "List.#{pick(~w[first last])}()"}

        8 ->
          {:int, "List.#{pick(~w[first last])}(#{number()})"}

        9 ->
          {:maybe, "Enum.at(#{number()})"}

        10 ->
          {:maybe, "Enum.find(#{test()})"}

        11 ->
          {:int, "Enum.find(#{number()}, #{test()})"}

        12 ->
          {:int, "Enum.reduce(#{number()}, #{reducer()})"}

        13 ->
          {:int, "Enum.reduce(#{number()}, #{reducer()})"}

        14 ->
          {:int, "Enum.reduce(#{reducer()})"}

        15 ->
          {:int,
           "then(&for(n <- &1, #{inside(test())}, reduce: #{number()}, do: (all -> #{pick(["all + n", "all - n", "max(all, n)", "n", "div(all, n)"])})))"}

        16 ->
          {:int,
           "Enum.reduce_while(#{number()}, fn n, all -> if(#{inside(test())}, do: {:cont, all + n}, else: {:halt, #{pick(["all", "n", "0"])}}) end)"}

        17 ->
          {:parts, "Enum.split_with(#{test()})"}

        18 ->
          {:int, "Enum.count(#{test()})"}

        19 ->
          {:text,
           "Enum.map_join(#{pick(["\",\"", "\",\"", "y"])}, #{pick(["&Integer.to_string/1", "& &1", "&{&1}"])})"}

        20 ->
          {:int,
           "Enum.map_reduce(#{number()}, &{&1, #{pick(["&1 + &2", "&2", "&1"])}}) |> elem(1)"}
      end

    after_last(kind, [code | done])
  end

  defp last({:list, :pair}, done) do
    case uniform(3) do
      1 ->
        after_last(:int, [
          "elem(#{pick([0, 1])})",
          "Enum.max_by(&elem(&1, #{pick([0, 1])}))" | done
        ])

      2 ->
        {:map, ["Map.new()" | done]}

      3 ->
        after_last(:int, [
          "Enum.reduce(#{number()}, fn {a, b}, all -> #{pick(["all + a", "all + a * b", "b"])} end)"
          | done
        ])
    end
  end

  defp last(kind, done) do
    {kind, [code]} = {kind, [elem(step(kind), 1)]}
    if code =~ "Enum.reject(&(&1 == []))", do: {kind, [code | done]}, else: {kind, done}
  end

  defp after_last(kind, done) when kind in [:int, :maybe] do
    case uniform(5) do
      1 -> {:int, ["then(&div(100, &1))" | done]}
      2 -> {:int, ["then(&(&1 + 1))" | done]}
      _ -> {kind, done}
    end
  end

  defp after_last(kind, done), do: {kind, done}

  # -- Small functions ---------------------------------------------------------------------------

  defp mapper, do: named(value())

  defp value do
    pick([
      "&1 + #{number()}",
      "&1 - y",
      "&1 * &1",
      "&1 * #{number()}",
      "abs(&1)",
      "-&1",
      "div(12, &1)",
      "rem(&1, 3)",
      "max(&1, #{number()})",
      "&1"
    ])
  end

  defp test,
    do:
      named(
        pick([
          "&1 > #{number()}",
          "&1 >= #{number()}",
          "&1 != #{number()}",
          "&1 == #{number()}",
          "rem(&1, 2) == 0",
          "&1 > y",
          "&1 < 5"
        ])
      )

  defp joined,
    do:
      pick([
        "&[&1, &1 + 1]",
        "&if(#{pick(["&1 > 0", "&1 >= 0"])}, do: [&1], else: [])",
        "&List.wrap/1",
        "&[abs(&1)]"
      ])

  defp reducer,
    do:
      named(
        pick([
          "&1 + &2",
          "&2 - &1",
          "max(&1, &2)",
          "&1 * &2",
          "&2 + &1 * &1",
          "div(&1, &2)",
          "div(&2, &1)",
          "abs(&1 - &2)",
          "&2 + 1",
          "&1"
        ])
      )

  defp named("&1"), do: "fn n -> n end"

  # An unused argument is written with an underscore.
  defp named(code) do
    code = code |> String.replace("&1", "n") |> String.replace("&2", "all")

    if code =~ "all",
      do: "fn #{if(code =~ ~r/\bn\b/, do: "n", else: "_")}, all -> #{code} end",
      else: "fn n -> #{code} end"
  end

  defp inside(function), do: Regex.run(~r/-> (.*) end$/, function) |> List.last()
  defp number, do: pick([0, 0, 1, 1, 2, 3, -1])

  # -- Promises ----------------------------------------------------------------------------------

  defp type({:list, element}), do: "[#{type(element)}]"
  defp type(:int), do: int()
  defp type(:maybe), do: if(uniform(3) == 1, do: int(), else: int() <> " | nil")
  defp type(:pair), do: "{#{int()}, #{int()}}"
  defp type(:parts), do: "{[#{int()}], [#{int()}]}"
  defp type(:text), do: "String.t()"
  defp type(:map), do: "%{#{int()} => #{int()}}"

  defp pick(list), do: Enum.at(list, uniform(length(list)) - 1)
  defp uniform(n), do: :rand.uniform(n)
end
