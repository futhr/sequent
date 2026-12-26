defmodule Sequent.ExamplesTest do
  use ExUnit.Case, async: true

  # Examples in the documentation of modules that have no test file of their own name.
  doctest Sequent.Peer
  doctest Sequent.Primitives.Patterns
  doctest Sequent.Size
  doctest Sequent.Reader
  doctest Sequent.Returning
  doctest Sequent.Runner
  doctest Sequent.Shapes
  doctest Sequent.Termination
  doctest Sequent.Termination.Measure
  doctest Sequent.Value

  # An example that no test runs is soon wrong, and nobody notices.
  test "all examples are run" do
    tests = Path.wildcard("test/**/*_test.exs") |> Enum.map_join(&File.read!/1)

    for file <- Path.wildcard("lib/**/*.ex"), code = File.read!(file), code =~ "iex>" do
      [_, module] = Regex.run(~r/^defmodule (\S+) do/m, code)
      short = module |> String.split(".") |> List.last()
      assert tests =~ ~r/doctest (#{Regex.escape(module)}|#{short})\n/, "no test for #{module}"
    end
  end
end
