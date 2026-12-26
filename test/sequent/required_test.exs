defmodule Sequent.RequiredTest do
  use ExUnit.Case, async: true

  alias Sequent.Laws
  alias Sequent.Program
  alias Sequent.Sweep
  alias Sequent.Test.Required

  @moduletag :engine
  @moduletag :soundness

  setup_all do
    program = Program.new(own: [Required])
    functions = Sweep.functions(program, [Required])
    {:ok, swept} = Sweep.run(program, functions, jobs: 4, runs: 0)

    {:ok, %{answers: written}} =
      Laws.run(program, Laws.goals(program, [Required]), jobs: 4, runs: 0)

    [raises, kept] =
      for kind <- [:never_raises, :keeps_spec],
          do: for(%{claim: {^kind, {_, name, _}}} = answer <- swept, do: {"#{name}", answer})

    written = for %{claim: {_, {_, name, _}}} = answer <- written, do: {"#{name}", answer}
    %{raises: Map.new(raises), kept: Map.new(kept), written: Map.new(written)}
  end

  defp starting(answers, start),
    do: Map.filter(answers, fn {name, _} -> String.starts_with?(name, start) end)

  defp verdicts(answers), do: Map.new(answers, fn {name, answer} -> {name, answer.verdict} end)

  test "a caller that breaks a condition is not proved, and the answer names the function",
       context do
    answers = starting(context.raises, "false_")
    kinds = Map.new(answers, fn {name, answer} -> {name, {answer.verdict, answer.kind}} end)

    assert %{
             "false_part" => {:unknown, :callee_requires},
             "false_pay" => {:unknown, :callee_requires},
             "false_rescued" => {:unknown, :callee_requires},
             "false_count" => {:unknown, :callee_requires},
             "false_both" => {:unknown, :callee_requires},
             "false_later" => {:unknown, :callee_requires},
             "false_nothing" => {:unknown, :empty_requires}
           } = kinds

    assert [%{reason: {:callee_requires, {Required, :pay, 1}}}] = answers["false_pay"].sites
  end

  # Both return `:none` for an empty list, although their `@spec` says `integer()`. `last/1` may do that, because it is called
  # with something that it does not allow.
  test "what a function returns after a broken condition is not said to fit", context do
    for name <- ["false_both", "false_later"] do
      assert %{verdict: :unknown, kind: :callee_requires, sites: [site | _]} = context.kept[name]
      assert site.reason == {:callee_requires, {Required, :last, 1}}
    end

    assert context.kept["true_last"].verdict == :proved
  end

  test "a function is asked about only for what its condition allows", context do
    assert %{
             "share" => :proved,
             "true_half" => :proved,
             "true_checked" => :proved,
             "true_count" => :proved,
             "true_last" => :proved
           } = verdicts(context.raises)
  end

  test "a condition that calls itself is followed to the rest of a list", context do
    raises = verdicts(context.raises)

    for name <- ["true_insert", "true_all", "true_length"],
        do: assert({name, raises[name]} == {name, :proved})

    # One breaks the condition, and one puts something in front of a sorted list.
    for name <- ["false_swapped", "false_in_front"],
        do: assert({name, raises[name]} == {name, :unknown})

    # This one keeps the condition and never ends, so everything rests on that.
    assert %{verdict: :proved_if, assumptions: [{:returns, {Required, :false_longer, 1}, _}]} =
             context.raises["false_longer"]
  end

  test "claims about functions with conditions", context do
    false_ones = starting(context.written, "false_")
    assert map_size(false_ones) == 6
    assert for({name, %{verdict: verdict}} when verdict != :unknown <- false_ones, do: name) == []
    true_ones = context.written |> starting("true_") |> verdicts()

    assert true_ones == %{
             "true_pay" => :proved,
             "true_twice" => :proved,
             "true_size" => :proved,
             "true_insert" => :proved
           }
  end

  test "contracts never support themselves", context do
    assert %{verdict: :proved} = context.written["count"]

    for name <- ["itself", "one_way", "other_way"],
        do: assert(%{verdict: :unknown} = context.written[name])
  end

  test "a condition that nothing passes proves nothing", context do
    for name <- ["false_nothing", "false_nothing_passes", "false_condition_raises"],
        do: assert(%{verdict: :unknown, kind: :empty_requires} = context.written[name])
  end
end
