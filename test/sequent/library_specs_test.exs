defmodule Sequent.LibrarySpecsTest do
  @moduledoc """
  What is believed about the results of the standard library, seen from a project that uses it. `Sequent.StdlibSpecsTest` runs the
  library itself.
  """
  use ExUnit.Case, async: true

  alias Sequent.Laws
  alias Sequent.Program
  alias Sequent.Sweep
  alias Sequent.Test.Versions

  @moduletag :soundness

  @code """
  defmodule Sequent.LibrarySpecsTest.Example do
    @spec right_count(map()) :: integer()
    def right_count(x), do: Enum.count(x)
    @spec right_count_guarded(term()) :: integer()
    def right_count_guarded(x) when is_map(x), do: Enum.count(x)
    @spec right_count_said(Enumerable.t()) :: integer()
    def right_count_said(x), do: Enum.count(x)
    @spec right_count_alias(Enum.t()) :: integer()
    def right_count_alias(x), do: Enum.count(x)
    @spec right_sort(term()) :: list()
    def right_sort(x) when is_list(x), do: Enum.sort(x)
    @spec right_drop(list(), integer()) :: list()
    def right_drop(x, y), do: Enum.drop(x, y)
    @spec right_drop_map(map()) :: list()
    def right_drop_map(x), do: Enum.drop(x, 1)
    @spec right_set(MapSet.t()) :: list()
    def right_set(x), do: Enum.sort(x)
    @spec right_range(Range.t()) :: list()
    def right_range(x), do: Enum.to_list(x)
    @spec right_steps(Enumerable.t()) :: list()
    def right_steps(x), do: x |> Enum.reject(&is_nil/1) |> Enum.uniq() |> Enum.sort()
    @spec right_concat(Enumerable.t()) :: Enumerable.t()
    def right_concat(x), do: Enum.concat(x, [1])
    @spec right_stream(Enumerable.t()) :: integer()
    def right_stream(x), do: x |> Stream.map(&{&1}) |> Enum.count()

    @spec right_split(String.t()) :: [String.t()]
    def right_split(x), do: String.split(x, ",")
    @spec right_split_sorted(String.t()) :: list()
    def right_split_sorted(x), do: Enum.sort(String.split(x, ","))
    @spec right_replace(String.t()) :: String.t()
    def right_replace(x), do: String.replace(x, ",", ";")
    @spec right_keys(map()) :: list()
    def right_keys(x), do: Map.keys(x)
    @spec right_pairs(map()) :: [{term(), term()}]
    def right_pairs(x), do: Map.to_list(x)
    @spec right_values_sorted(map()) :: list()
    def right_values_sorted(x), do: Enum.sort(Map.values(x))

    # `fn _, _ -> :a end` can be counted as well.
    @spec wrong_count(term()) :: integer()
    def wrong_count(x), do: Enum.count(x)
    @spec wrong_drop(term(), integer()) :: list()
    def wrong_drop(x, y) when is_list(x), do: Enum.drop(x, y)
    @spec wrong_drop_put_together(term(), term()) :: list()
    def wrong_drop_put_together(x, y), do: Enum.drop([x | y], 1)
    @spec wrong_split(term()) :: {list(), list()}
    def wrong_split(x) when is_list(x), do: Enum.split(x, 1)
    @spec wrong_reverse(list(), term()) :: list()
    def wrong_reverse(x, y) when is_list(y), do: Enum.reverse(x, y)
    @spec wrong_concat(term()) :: list()
    def wrong_concat(x) when is_list(x), do: Enum.drop(Enum.concat([1], x), 1)
    # An error comes back for `<<255>>`.
    @spec wrong_replace(String.t(), String.t()) :: String.t()
    def wrong_replace(x, y), do: String.replace("", x, y)
    @spec wrong_difference(list(), list()) :: [{atom(), list()}]
    def wrong_difference(x, y), do: List.myers_difference(x, y, fn a, b -> a > b end)
  end
  """

  test "a @spec of the library is believed where it is true, and nowhere else" do
    [binary] = Versions.compile(@code)
    program = Program.new(new: [binary])
    functions = Sweep.functions(program, [__MODULE__.Example])
    # Without runs, so that only the prover is asked.
    {:ok, answers} = Sweep.run(program, functions, runs: 0)

    proved =
      for %{claim: {:keeps_spec, {_, name, _}}, verdict: verdict} <- answers,
          verdict in [:proved, :proved_if, :proved_if_returns],
          do: Atom.to_string(name)

    names = for {_, _, name, _} <- functions, do: Atom.to_string(name)
    assert Enum.filter(proved, &String.starts_with?(&1, "wrong_")) == []
    assert Enum.filter(names, &String.starts_with?(&1, "right_")) -- proved == []
    assert length(names) == 26
  end

  # `Enum.drop/2` promises a list, and gives back `[[] | 1]` here. When both were said about one value, everything followed from it,
  # also that a call returns that always raises. A random law found that.
  test "two things that cannot both be true are never said about one result" do
    code = """
    defmodule Sequent.LibrarySpecsTest.Lies do
      use Sequent
      law raises(x :: list(), y :: integer()), do: Enum.drop([x | y], rem(0, x)) === []
      law other(x :: list(), y :: integer()), do: Enum.drop([x | y], rem(0, x)) === :no
    end
    """

    [binary] = Versions.compile(code)
    program = Program.new(new: [binary])
    goals = Laws.goals(program, [__MODULE__.Lies])
    {:ok, %{answers: answers}} = Laws.run(program, goals, runs: 0)
    assert Enum.map(answers, & &1.verdict) == [:unknown, :unknown]
  end
end
