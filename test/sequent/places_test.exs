defmodule Sequent.PlacesTest do
  use ExUnit.Case, async: true

  alias Sequent.Program
  alias Sequent.Sweep

  # Where something is that was not understood, by function.
  defp unknowns(sources) do
    Code.put_compiler_option(:debug_info, true)

    beams =
      for {file, source} <- sources, {module, beam} <- Code.compile_string(source, file) do
        :code.purge(module)
        :code.delete(module)
        beam
      end

    program = Program.new(new: beams)
    functions = Sweep.functions(program, Program.modules(program, :new))
    {:ok, answers} = Sweep.run(program, functions, runs: 0)

    for %{claim: {:never_raises, {_, name, _}}} = answer <- answers,
        into: %{},
        do: {name, for(unknown <- answer.unknowns, do: {unknown.at.module, unknown.at.line})}
  end

  test "a pattern in the head of a function is where that clause is, not where the call is" do
    found =
      unknowns([
        {"lib/inner.ex",
         """
         defmodule Places.Inner do
           # one
           # two
           # three
           # four
           # five
           def inner(<<a::utf8, _::binary>>), do: a
         end
         """},
        {"lib/outer.ex",
         """
         defmodule Places.Outer do
           @spec outer(binary()) :: integer()
           def outer(x) do
             Places.Inner.inner(x)
           end

           @spec direct(binary()) :: integer()
           def direct(""), do: 0
           def direct(<<a::utf8, _::binary>>), do: a
         end
         """}
      ])

    assert found == %{outer: [{Places.Inner, 7}], direct: [{Places.Outer, 9}]}
  end
end
