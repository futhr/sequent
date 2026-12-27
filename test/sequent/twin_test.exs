defmodule Sequent.TwinTest do
  @moduledoc "Private functions and contracts run in a copy of their module. It has to do what the original does."
  use ExUnit.Case, async: true

  alias Sequent.Generate
  alias Sequent.Program
  alias Sequent.Runner
  alias Sequent.Test
  alias Sequent.Twin

  @moduletag :soundness

  @modules [
    Test.Everyday,
    Test.Examples,
    Test.Claims.Money,
    Test.Claims.Access,
    Test.Claims.Data,
    Test.Rare,
    Test.Functions,
    Test.Shapes
  ]

  test "the copy and the original agree about every public function" do
    program = Program.new(own: @modules)

    compared =
      for module <- @modules,
          {:ok, {twin, binary}} = Twin.build(Program.beam(program, module)),
          _ = Twin.load([{twin, binary}]),
          {name, arity} <- module.__info__(:functions),
          function = {:new, module, name, arity},
          [signature | _] <- [Program.signatures(program, function)],
          {:ok, inputs} <- [
            Generate.arguments(program, {:new, module}, signature,
              count: 60,
              seed: {module, name}
            )
          ] do
        run = fn module -> inputs |> Runner.each(&apply(module, name, &1)) |> shown(module) end
        assert {function, run.(twin)} == {function, run.(module)}
        function
      end

    assert length(compared) > 60
  end

  # The copy has another name, and that is all that may show. The name of an anonymous function has a number that depends on
  # the module.
  defp shown(outcomes, module) do
    for outcome <- outcomes do
      outcome
      |> inspect(limit: :infinity, printable_limit: :infinity)
      |> String.replace(inspect(module), "M")
      |> String.replace(~r/#Function<[0-9.]+/, "#Function<")
    end
  end
end
