defmodule Sequent.TrustedSpecsTest do
  use ExUnit.Case, async: true

  alias Sequent.Program
  alias Sequent.Sweep

  @source """
  defmodule Trusting do
    # Nobody can tell what is stored, so this `@spec` can neither be proved nor refuted.
    @spec stored([atom()]) :: integer()
    def stored([]), do: :persistent_term.get(__MODULE__, 0)
    def stored([_ | rest]), do: stored(rest)

    @spec needs_it([atom()]) :: integer()
    def needs_it(keys), do: stored(keys) + 1

    @spec does_not_need_it([atom()]) :: integer()
    def does_not_need_it(keys) do
      _ = stored(keys)
      1
    end

    @spec may_raise(atom()) :: integer()
    def may_raise(key) do
      case :persistent_term.get(key, 0) do
        "none" -> raise "nothing is stored"
        other -> other
      end
    end

    @spec leans_on_it(atom()) :: integer()
    def leans_on_it(key), do: may_raise(key) + 1

    @spec proved(integer()) :: integer()
    def proved(x), do: x + 1

    @spec needs_a_proved_one(integer()) :: integer()
    def needs_a_proved_one(x), do: proved(x) * 2
  end
  """

  setup_all do
    Code.put_compiler_option(:debug_info, true)
    [{module, beam}] = Code.compile_string(@source, "lib/trusting.ex")
    :code.purge(module)
    :code.delete(module)
    program = Program.new(new: [beam])
    {:ok, answers} = Sweep.run(program, Sweep.functions(program, [module]), runs: 0)
    %{answers: Map.new(answers, &{claim(&1.claim), &1})}
  end

  defp claim({kind, {_, name, _}}), do: {kind, name}

  defp specs(answer), do: for({:spec, {_, name, _}} <- answer.assumptions, do: name)

  test "a `@spec` that nobody could prove is named where it is needed", %{answers: answers} do
    for kind <- [:never_raises, :keeps_spec] do
      answer = answers[{kind, :needs_it}]
      assert {kind, answer.verdict} == {kind, :proved_if}
      assert {:spec, {Trusting, :stored, 1}} in answer.assumptions
    end
  end

  test "it is not named where the claim holds without it", %{answers: answers} do
    for kind <- [:never_raises, :keeps_spec] do
      answer = answers[{kind, :does_not_need_it}]
      assert {kind, specs(answer)} == {kind, []}
      assert answer.verdict in [:proved, :proved_if]
    end
  end

  # A `@spec` speaks of what is returned. Taken for more, it would say here that "none" is an integer, so nothing could raise.
  test "a `@spec` says nothing about calls that raise", %{answers: answers} do
    answer = answers[{:never_raises, :leans_on_it}]
    assert answer.verdict == :unknown
    assert :raise in Enum.map(answer.sites, & &1.reason)
    refute :arithmetic in Enum.map(answer.sites, &elem_or_self(&1.reason))
    assert answers[{:keeps_spec, :leans_on_it}].verdict == :proved_if_returns
  end

  defp elem_or_self({reason, _}), do: reason
  defp elem_or_self(reason), do: reason

  test "one that is proved is nothing to name", %{answers: answers} do
    for kind <- [:never_raises, :keeps_spec],
        do: assert(answers[{kind, :needs_a_proved_one}].verdict == :proved)
  end
end
