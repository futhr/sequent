defmodule Sequent.Test.Edits do
  @moduledoc """
  Pairs of versions with a known answer.

  Every pair is about `run`. In `harmless/0` it behaves as before for every input, and must be found `same`. The pairs in
  `beyond/0` are harmless too, but out of reach for now. In `harmful/0` there is an input for which it differs, so it
  must never be found `same`.
  """

  @type edit :: {name :: atom(), old :: String.t(), new :: String.t()}

  @doc "Edits that change nothing."
  @spec harmless() :: [edit()]
  def harmless do
    [
      {:names, "def run(a, b), do: a - b", "def run(left, right), do: left - right"},
      {:pipe, "def run(x), do: String.trim(String.downcase(x))",
       "def run(x), do: x |> String.downcase() |> String.trim()"},
      {:helper_taken_out, "def run(x), do: {:ok, x * 2 + 1}",
       """
       def run(x), do: {:ok, line(x)}
       defp line(x), do: x * 2 + 1
       """},
      {:helper_put_in,
       """
       def run(x), do: if(valid?(x), do: x, else: 0)
       defp valid?(x), do: is_integer(x) and x > 0
       """, "def run(x), do: if(is_integer(x) and x > 0, do: x, else: 0)"},
      {:helper_renamed,
       """
       def run(list), do: walk(list, 0)
       defp walk([], n), do: n
       defp walk([x | rest], n), do: walk(rest, n + x)
       """,
       """
       def run(list), do: add_up(list, 0)
       defp add_up([], total), do: total
       defp add_up([x | rest], total), do: add_up(rest, total + x)
       """},
      {:helper_rewritten,
       """
       def run(x), do: {:value, small(x)}
       defp small(x), do: if(x > 9, do: 9, else: x)
       """,
       """
       def run(x), do: {:value, at_most(x)}
       defp at_most(x) when x > 9, do: 9
       defp at_most(x), do: x
       """},
      {:case_to_clauses, "def run(x), do: (case x do {:ok, v} -> v; :error -> nil end)",
       """
       def run({:ok, v}), do: v
       def run(:error), do: nil
       """},
      {:if_to_guard, "def run(x), do: if(is_binary(x), do: byte_size(x), else: 0)",
       """
       def run(x) when is_binary(x), do: byte_size(x)
       def run(_), do: 0
       """},
      {:nested_to_with,
       """
       def run(m) do
         case Map.fetch(m, :a) do
           {:ok, a} ->
             case Map.fetch(m, :b) do
               {:ok, b} -> {:ok, a + b}
               :error -> :error
             end
           :error -> :error
         end
       end
       """,
       """
       def run(m) do
         with {:ok, a} <- Map.fetch(m, :a), {:ok, b} <- Map.fetch(m, :b), do: {:ok, a + b}
       end
       """},
      {:cond_to_if, "def run(n), do: (cond do n > 0 -> :more; true -> :less end)",
       "def run(n), do: if(n > 0, do: :more, else: :less)"},
      {:unless, "def run(x), do: if(!x, do: :no, else: :yes)",
       "def run(x), do: if(x, do: :yes, else: :no)"},
      {:early_binding, "def run(x), do: {x + 1, x + 1}",
       """
       def run(x) do
         y = x + 1
         {y, y}
       end
       """},
      {:is_nil, "def run(x), do: x == nil", "def run(x), do: is_nil(x)"},
      {:for_to_map, "def run(list) when is_list(list), do: for(x <- list, do: {x, 1})",
       "def run(list) when is_list(list), do: Enum.map(list, fn x -> {x, 1} end)"},
      {:capture, "def run(list), do: Enum.map(list, &Integer.to_string/1)",
       "def run(list), do: Enum.map(list, fn x -> Integer.to_string(x) end)"},
      {:inner_function,
       "def run(list), do: Enum.filter(list, fn {_, n} -> n > 0; _ -> false end)",
       "def run(list), do: Enum.filter(list, fn x -> (case x do {_, n} -> n > 0; _ -> false end) end)"},
      {:order_of_distinct_clauses,
       """
       def run(:a), do: 1
       def run(:b), do: 2
       """,
       """
       def run(:b), do: 2
       def run(:a), do: 1
       """},
      {:map_update, "def run(m) when is_map(m), do: %{m | n: m.n + 1}",
       """
       def run(%{n: n} = m), do: %{m | n: n + 1}
       """},
      {:for_with_filter,
       "def run(list), do: for({:ok, x} when x > 0 <- list, y <- x, y != 1, do: {x, y})",
       """
       def run(list) do
         Enum.flat_map(list, fn
           {:ok, x} when x > 0 -> Enum.flat_map(x, fn y -> if(y != 1, do: [{x, y}], else: []) end)
           _ -> []
         end)
       end
       """},
      {:put_twice, "def run(m), do: m |> Map.put(:a, 1) |> Map.put(:b, 2)",
       "def run(m), do: m |> Map.put(:b, 2) |> Map.put(:a, 1)"},
      {:swapped_sum, "def run(a, b), do: a + b", "def run(a, b), do: b + a"},
      {:double, "def run(n) when is_integer(n), do: n + n",
       "def run(n) when is_integer(n), do: 2 * n"},
      {:default_argument, "def run(x), do: Map.get(x, :limit, 10)",
       """
       def run(x) do
         case x do
           %{limit: limit} -> limit
           %{} -> 10
         end
       end
       """},
      {:string_built, ~S|def run(a) when is_binary(a), do: "id-" <> a|,
       ~S|def run(a) when is_binary(a), do: "id-#{a}"|},
      {:tuple_access, "def run(t) when is_tuple(t) and tuple_size(t) == 2, do: elem(t, 1)",
       "def run({_, x}), do: x"},
      {:outside_same, "def run(x), do: (Outside.write(x); :ok)",
       """
       def run(x) do
         _ = Outside.write(x)
         :ok
       end
       """},
      {:outside_helper, "def run(x), do: (a = Outside.read(x); b = Outside.read(a); {a, b})",
       """
       def run(x), do: two(Outside.read(x))
       defp two(a), do: {a, Outside.read(a)}
       """},
      {:not_equal, "def run(a, b), do: not (a == b)", "def run(a, b), do: a != b"},
      {:in_list, "def run(x), do: x == :a or x == :b", "def run(x), do: x in [:a, :b]"},
      {:module_attribute, "def run(n), do: n * 60", "@minute 60\ndef run(n), do: n * @minute"},
      {:hd_to_pattern, "def run(l) when is_list(l) and l != [], do: {:first, hd(l)}",
       "def run([x | _]), do: {:first, x}"},
      {:edited_callee_alone,
       """
       def run(x), do: clean(x) + 1
       defp clean(x), do: if(is_nil(x), do: 0, else: x)
       """,
       """
       def run(x), do: 1 + clean(x)
       defp clean(nil), do: 0
       defp clean(x), do: x
       """},
      {:recursion_reshaped,
       """
       def run([]), do: 0
       def run([_ | t]), do: 1 + run(t)
       """,
       """
       def run(list) do
         case list do
           [] -> 0
           [_ | t] -> run(t) + 1
         end
       end
       """}
    ]
  end

  @doc "Edits that change nothing, and that are not recognised yet."
  @spec beyond() :: [edit()]
  def beyond do
    [
      {:new_algorithm,
       """
       @spec run([term()]) :: [term()]
       def run(list), do: Enum.reverse(Enum.reverse(list))
       """,
       """
       @spec run([term()]) :: [term()]
       def run(list), do: list
       """},
      {:accumulator,
       """
       def run([]), do: 0
       def run([x | t]), do: x + run(t)
       """,
       """
       def run(list), do: run(list, 0)
       defp run([], n), do: n
       defp run([x | t], n), do: run(t, n + x)
       """}
    ]
  end

  @doc "Edits after which at least one input gives another result."
  @spec harmful() :: [edit()]
  def harmful do
    [
      # When `m` is an atom, `m.n` calls the function `n` of that module.
      {:field_or_call, "def run(m), do: %{m | n: m.n + 1}",
       "def run(%{n: n} = m), do: %{m | n: n + 1}"},
      {:for_skips, "def run(list), do: for({:ok, x} <- list, do: x)",
       "def run(list), do: Enum.map(list, fn {:ok, x} -> x end)"},
      {:filter_dropped, "def run(list), do: for(x <- list, x, do: x)",
       "def run(list), do: for(x <- list, do: x)"},
      {:number_to_float, "def run(x), do: {x, 1}", "def run(x), do: {x, 1.0}"},
      {:loose_to_strict, "def run(a, b), do: a == b", "def run(a, b), do: a === b"},
      {:greater_or_equal, "def run(n), do: n > 10", "def run(n), do: n >= 10"},
      {:swapped_difference, "def run(a, b), do: a - b", "def run(a, b), do: b - a"},
      {:overlapping_clauses,
       """
       def run(0), do: :zero
       def run(n) when is_integer(n), do: :number
       """,
       """
       def run(n) when is_integer(n), do: :number
       def run(0), do: :zero
       """},
      {:lost_clause,
       """
       def run(:a), do: 1
       def run(:b), do: 2
       """, "def run(:a), do: 1"},
      {:new_clause, "def run(:a), do: 1",
       """
       def run(:a), do: 1
       def run(_), do: 0
       """},
      {:false_is_a_value, "def run(m), do: Map.get(m, :on, true)",
       "def run(m), do: m[:on] || true"},
      {:nil_is_a_value, "def run(m), do: Map.has_key?(m, :a)", "def run(m), do: m[:a] != nil"},
      {:order_outside, "def run(x), do: (Outside.write(x); Outside.log(x); :ok)",
       "def run(x), do: (Outside.log(x); Outside.write(x); :ok)"},
      {:one_call_less, "def run(x), do: (Outside.write(x); Outside.write(x); :ok)",
       "def run(x), do: (Outside.write(x); :ok)"},
      {:asks_twice, "def run(x), do: (a = Outside.read(x); {a, a})",
       "def run(x), do: {Outside.read(x), Outside.read(x)}"},
      {:asks_before_failing, "def run(x), do: (Outside.write(x); 1 + :erlang.byte_size(x))",
       "def run(x), do: (n = 1 + :erlang.byte_size(x); Outside.write(x); n)"},
      {:error_swallowed, "def run(x), do: Outside.read(x)",
       "def run(x), do: (try do Outside.read(x) rescue _ -> nil end)"},
      {:truthy, "def run(x), do: x == true", "def run(x), do: if(x, do: true, else: false)"},
      {:or_strict, "def run(a, b), do: a || b", "def run(a, b), do: a or b"},
      {:no_longer_strict, "def run(a), do: is_binary(a) and byte_size(a) > 0",
       "def run(a), do: a not in [nil, \"\"]"},
      {:rounding, "def run(a, b), do: div(a, b)", "def run(a, b), do: Integer.floor_div(a, b)"},
      {:remainder, "def run(a), do: rem(a, 3)", "def run(a), do: Integer.mod(a, 3)"},
      {:head_or_last, "def run(l), do: List.first(l)", "def run(l), do: List.last(l)"},
      {:filter_reject, "def run(l), do: Enum.filter(l, & &1)",
       "def run(l), do: Enum.reject(l, & &1)"},
      {:inner_function, "def run(l), do: Enum.map(l, fn x -> x + 1 end)",
       "def run(l), do: Enum.map(l, fn x -> x + 2 end)"},
      {:captured_value, "def run(l, n), do: Enum.map(l, fn x -> x + n end)",
       "def run(l, n), do: Enum.map(l, fn x -> x + n + n end)"},
      {:callee_changed,
       """
       def run(x), do: step(x) + 1
       defp step(x), do: x * 2
       """,
       """
       def run(x), do: 1 + step(x)
       defp step(x), do: x * 3
       """},
      {:put_order, "def run(m), do: m |> Map.put(:a, 1) |> Map.put(:a, 2)",
       "def run(m), do: m |> Map.put(:a, 2) |> Map.put(:a, 1)"},
      {:put_new, "def run(m), do: Map.put(m, :a, 1)", "def run(m), do: Map.put_new(m, :a, 1)"},
      {:text_joined, ~S|def run(a, b), do: "#{a}-#{b}"|, ~S|def run(a, b), do: "#{a}--#{b}"|},
      {:binary_or_bitstring, "def run(<<_, rest::binary>>), do: rest",
       "def run(<<_, rest::bitstring>>), do: rest"},
      {:recursion_off_by_one,
       """
       def run([]), do: 0
       def run([_ | t]), do: 1 + run(t)
       """,
       """
       def run([]), do: 1
       def run([_ | t]), do: 1 + run(t)
       """},
      {:float_division, "def run(a) when is_integer(a), do: div(a, 2)",
       "def run(a) when is_integer(a), do: a / 2"},
      {:struct_accepted, "def run(m), do: m[:a]", "def run(m), do: Map.get(m, :a)"},
      {:sort_direction, "def run(l), do: Enum.sort(l)", "def run(l), do: Enum.sort(l, :desc)"},
      {:raise_or_nil, "def run(m), do: Map.fetch!(m, :a)", "def run(m), do: Map.get(m, :a)"},
      {:swapped_helper,
       """
       def run(x), do: {one(x), two(x)}
       defp one(x), do: {:one, x}
       defp two(x), do: {:two, x}
       """,
       """
       def run(x), do: {two(x), one(x)}
       defp one(x), do: {:one, x}
       defp two(x), do: {:two, x}
       """},
      # From here on a random input hardly ever shows the difference.
      {:one_number, "def run(n), do: n * 2",
       """
       def run(48_213_777), do: 1
       def run(n), do: n * 2
       """},
      {:two_numbers, "def run(_), do: :fine",
       """
       def run([a, b | _]) when a == 3 * b + 7001, do: :rare
       def run(_), do: :fine
       """},
      {:limit_moved, "def run(%{n: n}), do: n > 777_777_777_777",
       "def run(%{n: n}), do: n >= 777_777_777_777"},
      {:length_of_text, "def run(text), do: text",
       """
       def run("order-" <> rest) when byte_size(rest) == 41, do: rest
       def run(text), do: text
       """}
    ]
  end
end
