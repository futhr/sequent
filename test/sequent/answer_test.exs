defmodule Sequent.AnswerTest do
  use ExUnit.Case, async: true

  alias Sequent.Answer
  alias Sequent.Report
  alias Sequent.Test.Versions

  @verdicts [:proved, :proved_if, :proved_if_returns, :unknown, :aborted, :refuted]

  test "of two verdicts the weaker one counts, whichever comes first" do
    for {a, i} <- Enum.with_index(@verdicts), {b, j} <- Enum.with_index(@verdicts) do
      weaker = Enum.at(@verdicts, max(i, j))
      assert {a, b, Answer.weakest([a, b])} == {a, b, weaker}

      for c <- @verdicts,
          do: assert(Answer.weakest([a, b, c]) == Answer.weakest([Answer.weakest([a, b]), c]))
    end

    # Nothing that has to hold holds.
    assert Answer.weakest([]) == :proved
  end

  # One is in the way of three functions, one of two, and one of one.
  @tag :engine
  test "the summary has the parts that are in the way, those that matter most first" do
    program =
      Versions.single("""
      defmodule Ways do
        @spec a(term()) :: :ok
        def a(x), do: once(:ets.info(x))
        @spec b(term()) :: :ok
        def b(x), do: once({:ets.info(x), :ets.lookup(x, 1)})
        @spec c(term()) :: :ok
        def c(x), do: once({:ets.info(x), :ets.lookup(x, 1), :ets.tab2list(x)})
        defp once(x), do: if(x == {}, do: :ok, else: x)
      end
      """)

    functions = Sequent.Sweep.functions(program, [Ways])
    {:ok, answers} = Sequent.Sweep.run(program, functions, runs: 0, jobs: 2)
    text = answers |> Report.summary() |> IO.iodata_to_binary()
    [_, parts] = String.split(text, "Not understood, and part of an unknown:\n")

    listed =
      for line <- String.split(parts, "\n", trim: true),
          do: line |> String.split() |> List.to_tuple()

    counts = for {count, _} <- listed, do: String.to_integer(count)

    assert ["1", "2", "3"] -- for({count, _} <- listed, do: count) == []
    assert counts == Enum.sort(counts, :desc)

    for {name, function} <- [
          {"3", ":ets.info/1"},
          {"2", ":ets.lookup/2"},
          {"1", ":ets.tab2list/1"}
        ],
        do: assert({name, function} in listed)
  end
end
