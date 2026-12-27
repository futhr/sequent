defmodule Sequent.Cache.CounterexamplesTest do
  use ExUnit.Case, async: true

  alias Sequent.Cache.Counterexamples
  alias Sequent.Check
  alias Sequent.Program
  alias Sequent.Store
  alias Sequent.Test.Versions

  @moduletag :tmp_dir
  @hash :erlang.crc32("48213777")

  defp check(body, store) do
    beams =
      Versions.compile("""
      defmodule Sequent.Test.Repaired do
        use Sequent
        @ensures result >= 0
        @spec run(integer()) :: integer()
        #{body}
      end
      """)

    # It has to be there to be run.
    [beam] = beams
    {:module, module} = :code.load_binary(Sequent.Test.Repaired, ~c"lib/example.ex", beam)
    on_exit(fn -> :code.purge(module) && :code.delete(module) end)

    program = Program.new(new: beams, own: [Sequent.Test.Repaired])
    {:ok, answers} = Check.run(program, [Sequent.Test.Repaired], store: store, jobs: 1)
    Map.new(answers, fn %{claim: {kind, _}} = answer -> {kind, answer} end)
  end

  @tag :engine
  test "the call that failed is tried first after an edit", %{tmp_dir: folder} do
    store = Store.open(Path.join(folder, "answers"))
    # The number stands in the code, so it is found. In the next versions it does not.
    first = "def run(n), do: if(n == 48_213_777, do: -1, else: 0)"
    hidden = "if(:erlang.crc32(Integer.to_string(n)) == #{@hash}, do: -1, else: 0)"

    assert %{ensures: %{verdict: :refuted, example: example}} = check(first, store)
    assert example.arguments == [48_213_777]

    assert %{ensures: %{verdict: :unknown}} = check("def run(n), do: #{hidden}", nil)
    assert %{ensures: %{verdict: :refuted} = answer} = check("def run(n), do: #{hidden}", store)
    assert answer.example.arguments == [48_213_777]

    # It is only tried. When it is not allowed any more, or does not fail, nothing is said about it.
    for body <- ["@requires n < 1000\ndef run(n), do: #{hidden}", "def run(n), do: abs(n)"] do
      assert %{ensures: %{verdict: verdict}} = check(body, store)
      assert verdict in [:proved, :unknown]
    end
  end

  test "what cannot be used in another run is not kept", %{tmp_dir: folder} do
    store = Store.open(Path.join(folder, "answers"))
    claims = for name <- [:one, :two, :three], do: {:never_raises, {Some, name, 1}}
    [one, two, three] = claims

    assert Counterexamples.keep(store, one, %{
             arguments: [%{a: {1, fn -> 1 end}}],
             outcome: :limit
           }) ==
             :ok

    assert Counterexamples.keep(store, two, %{arguments: [1..2, "a" | [nil]], outcome: :limit}) ==
             :ok

    assert Counterexamples.inputs(store, claims) == [[1..2, "a", nil]]
    assert Counterexamples.inputs(store, [one, three]) == []
    assert Counterexamples.inputs(nil, claims) == []
    assert Counterexamples.keep(nil, one, %{arguments: [1], outcome: :limit}) == :ok
  end
end
