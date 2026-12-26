defmodule Sequent.Test.Pieces do
  @moduledoc """
  Edits of one place in a function that is otherwise as it was, for tests of `Sequent.Against.Edits`.

  Each entry has a name, the old and the new version of the function `f`, and what both have in common.
  """

  @type edit :: {atom(), old :: String.t(), new :: String.t(), common :: String.t()}

  @doc "Edits that change nothing."
  @spec same() :: [edit()]
  def same do
    [
      {:after_an_effect, "def f(x), do: (IO.puts(x); [x] ++ [])",
       "def f(x), do: (IO.puts(x); [x])", ""},
      {:between_effects, "def f(x), do: {IO.puts(x), hd(x), IO.puts(1)}",
       "def f(x), do: {IO.puts(x), hd(tl([1 | x])), IO.puts(1)}", ""},
      {:in_a_branch,
       "def f(x), do: (case File.read(x) do {:ok, y} -> [y] ++ []; other -> other end)",
       "def f(x), do: (case File.read(x) do {:ok, y} -> [y]; other -> other end)", ""},
      {:renamed_too, "def f(x), do: (y = File.read(x); IO.inspect(y); [y] ++ [])",
       "def f(z), do: (a = File.read(z); IO.inspect(a); [a])", ""},
      {:in_a_function, "def f(x), do: Enum.each(x, fn a -> IO.puts([a] ++ []) end)",
       "def f(x), do: Enum.each(x, fn b -> IO.puts([b]) end)", ""},
      {:two_places, "def f(x), do: {[x] ++ [], IO.puts(x), x == x}",
       "def f(x), do: {[x], IO.puts(x), true}", ""},
      {:before_a_sort,
       "def f(x), do: x |> Enum.map(fn a -> {a} end) |> Enum.sort() |> IO.inspect()",
       "def f(x), do: x |> Enum.flat_map(fn a -> [{a}] end) |> Enum.sort() |> IO.inspect()",
       "@spec f(list()) :: term()"},
      {:after_a_sort,
       "def f(x), do: x |> Enum.sort() |> Enum.filter(fn a -> a < 5 end) |> IO.inspect()",
       "def f(x), do: x |> Enum.sort() |> Enum.split_with(fn a -> a < 5 end) |> elem(0) |> IO.inspect()",
       "@spec f(list()) :: term()"},
      {:between_two_calls,
       "def f(x), do: x |> then(&Enum.dedup(&1)) |> Enum.reject(fn a -> a < 5 end) |> Enum.chunk_every(2)",
       "def f(x), do: x |> then(&Enum.dedup(&1)) |> then(&for(a <- &1, not (a < 5), do: a)) |> Enum.chunk_every(2)",
       "@spec f([integer()]) :: term()"}
    ]
  end

  @doc "Edits that change something. Each could be missed by a careless comparison."
  @spec different() :: [edit()]
  def different do
    [
      {:order_of_effects, "def f(x), do: {IO.puts(x), IO.puts([x] ++ [])}",
       "def f(x), do: {IO.puts([x]), IO.puts(x)}", ""},
      {:an_effect_is_gone, "def f(x), do: (IO.puts(x); [x] ++ [])", "def f(x), do: [x]", ""},
      {:arguments_swapped, "def f(a, b), do: (IO.puts(1); a - b)",
       "def f(b, a), do: (IO.puts(1); a - b)", ""},
      {:used_further_down, "def f(x), do: (y = x + 1; IO.puts(1); y)",
       "def f(x), do: (y = x + 2; IO.puts(1); y)", ""},
      {:another_name_is_used,
       "def f(x), do: (y = File.read(x); z = File.read(y); IO.puts(1); {y, z})",
       "def f(x), do: (y = File.read(x); z = File.read(y); IO.puts(1); {z, y})", ""},
      # In the second clause, `n` is no argument. What the `@spec` says about the first one does not count for it.
      {:a_name_of_another_clause,
       "def f(n, 0), do: IO.puts(n)\ndef f({n}, _), do: {IO.puts(1), is_atom(n)}",
       "def f(n, 0), do: IO.puts(n)\ndef f({n}, _), do: {IO.puts(1), false}",
       "@spec f(integer() | {term()}, integer()) :: term()"},
      {:one_does_not_return, "def f(x), do: (IO.puts(1); if(is_list(x), do: length(x), else: 0))",
       "def f(x), do: (IO.puts(1); length(x))", ""},
      # `Enum.random(x)` stands in both, but only one version calls it in any case.
      {:called_in_a_branch, "def f(x), do: {IO.puts(1), if(x == [], do: 0, else: hd(x) - hd(x))}",
       "def f(x), do: {IO.puts(1), hd(x) - hd(x)}", "@spec f([integer()]) :: term()"},
      {:a_helper_was_changed, "def f(x), do: (IO.puts(1); [g(x)] ++ [])\ndef g(x), do: {x, 1}",
       "def f(x), do: (IO.puts(1); [g(x)])\ndef g(x), do: {x, 2}", ""},
      {:an_order_was_changed,
       "def f(x), do: (IO.puts(1); Enum.sort([2, x] ++ [], __MODULE__))\ndef compare(a, b), do: if(a < b, do: :lt, else: :gt)",
       "def f(x), do: (IO.puts(1); Enum.sort([2, x], __MODULE__))\ndef compare(a, b), do: if(a > b, do: :lt, else: :gt)",
       ""},
      {:it_calls_itself, "def f(0), do: 0\ndef f(n), do: (IO.puts(n); f(n - 1) + 0)",
       "def f(0), do: 0\ndef f(n), do: (IO.puts(n); f(n - 1) + 1)", ""}
    ]
  end

  @doc "Both versions of some edits as source code. Every function `f` has a module of its own below `root`."
  @spec sources([edit()], module()) :: %{old: String.t(), new: String.t()}
  def sources(edits, root) do
    for {side, at} <- [old: 1, new: 2], into: %{} do
      {side, Enum.map_join(edits, "\n\n", &module(root, &1, elem(&1, at)))}
    end
  end

  defp module(root, {name, _, _, common}, code) do
    """
    defmodule #{inspect(root)}.#{Macro.camelize("#{name}")} do
      #{common}
      #{code}
    end
    """
  end
end
