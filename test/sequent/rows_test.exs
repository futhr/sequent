defmodule Sequent.RowsTest do
  use ExUnit.Case, async: true

  alias Sequent.Reader
  alias Sequent.Rows

  doctest Sequent.Rows

  defp rows(body) do
    Code.put_compiler_option(:debug_info, true)
    name = "Sequent.RowsTest.M#{System.unique_integer([:positive])}"
    source = "defmodule #{name} do\n#{body}\nend"
    # What the compiler thinks of these small functions does not matter here.
    {[{module, beam}], _} =
      Code.with_diagnostics(fn -> Code.compile_string(source, "lib/m.ex") end)

    :code.purge(module)
    :code.delete(module)
    {:ok, read} = Reader.beam(beam)
    # The name of the module is part of the code only where it is mentioned.
    Rows.of(read)
  end

  defp digest(rows, what), do: elem(Map.fetch!(rows, what), 0)

  @code "def f(x) do\n  y = if x, do: 1, else: 2\n  y + 1\nend"

  test "a function that moved is the same, and its lines say where it went" do
    here = rows(@code)
    there = rows("def g(a), do: if(a, do: 1, else: a || 2)\n\n" <> @code)
    f = {:clauses, {:f, 1}}
    assert digest(here, f) == digest(there, f)
    {_, lines, _} = here[f]
    {_, moved, _} = there[f]
    assert Enum.map(lines, &(&1 + 2)) == moved
    assert Enum.uniq(lines) == [2, 3, 4]
  end

  test "a line that the code itself speaks of is no position" do
    f = {:clauses, {:f, 0}}
    assert digest(rows("def f, do: [line: 5]"), f) != digest(rows("def f, do: [line: 6]"), f)

    assert digest(rows("def f, do: {:a, [line: 5], []}"), f) !=
             digest(rows("def f, do: {:a, [line: 6], []}"), f)
  end

  test "one digest for each thing in the module" do
    before =
      "@type t :: 0..9\n@spec f(t()) :: t()\ndef f(x), do: x\ndefp g(x), do: x\ndef h(x), do: g(x)"

    first = rows(before)

    for {from, to, changed} <- [
          {"0..9", "0..8", [{:type, {:t, 0}}]},
          {":: t()\ndef", ":: 0..9\ndef", [{:spec, {:f, 1}}]},
          {"g(x), do: x", "g(x), do: -x", [{:clauses, {:g, 1}}]},
          {"defp g", "def g", [{:public, {:g, 1}}]}
        ] do
      second = rows(String.replace(before, from, to))
      keys = Enum.uniq(Map.keys(first) ++ Map.keys(second))
      differ = for key <- keys, digest_or_nil(first, key) != digest_or_nil(second, key), do: key
      assert {to, differ} == {to, changed}
    end
  end

  defp digest_or_nil(rows, key), do: if(rows[key], do: elem(rows[key], 0))

  test "the modules that something mentions" do
    rows = rows("@spec f(Range.t()) :: atom()\ndef f(_), do: [Enum, :enum]")
    assert {_, _, [Range]} = rows[{:spec, {:f, 1}}]
    assert {_, _, [Enum]} = rows[{:clauses, {:f, 1}}]
  end
end
