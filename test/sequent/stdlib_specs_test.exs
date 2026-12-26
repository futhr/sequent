defmodule Sequent.StdlibSpecsTest do
  @moduledoc """
  The `@spec`s of the standard library are on the list of trusted parts. This runs the real functions and checks what they
  return against their `@spec`s. It also checks the generator and the value checker against real types.
  """
  use ExUnit.Case, async: true

  alias Sequent.Generate
  alias Sequent.Library
  alias Sequent.Primitives.Lists
  alias Sequent.Program
  alias Sequent.Runner
  alias Sequent.Types.Form
  alias Sequent.Types.Member

  @count 60

  setup_all do
    program = Program.new()

    functions =
      for module <- Library.trusted_specs(),
          {name, arity} <- Program.exports(program, :new, module),
          Library.trusted_spec?({module, name, arity}) and
            Library.purity({module, name, arity}) == :pure,
          Program.signatures(program, {:new, module, name, arity}) != [],
          do: {:new, module, name, arity}

    %{program: program, functions: functions}
  end

  # The functions are split into parts that run at the same time.
  for part <- 0..3 do
    test "library functions return what their @spec says, part #{part}", %{
      program: program,
      functions: functions
    } do
      results =
        functions
        |> Enum.drop(unquote(part))
        |> Enum.take_every(4)
        |> Enum.map(&check(program, &1))

      wrong = for {_, [first | _]} <- results, do: first
      assert wrong == [], Enum.map_join(wrong, "\n", &inspect/1)
      assert results |> Enum.map(&elem(&1, 0)) |> Enum.sum() > 1_000
    end
  end

  # Two sources: the table of the evaluator, and the real functions on random collections.
  test "walking a proper collection fails only when the given function does", %{program: program} do
    for {{module, name, arity}, {position, callback, returns}} <- Lists.walks() do
      result =
        if returns == :boolean,
          do: {:form, {:union, [{:form, {:literal, true}}, {:form, {:literal, false}}]}},
          else: {:form, :any}

      list = {:form, {:list, {:form, :any}, false}}
      collection = if module == Enum, do: {:form, {:union, [list, {:form, :map}]}}, else: list

      types =
        for index <- 0..(arity - 1) do
          cond do
            index == position -> collection
            index == callback -> {:form, {:function, 1, result}}
            true -> {:form, :any}
          end
        end

      {:ok, inputs} = Generate.values(program, types, seed: {:walks, name}, count: 60)

      for arguments <- inputs do
        outcome = Runner.run(fn -> apply(module, name, arguments) end)
        assert match?({:returned, _}, outcome), inspect({module, name, arguments, outcome})
      end
    end
  end

  # How many calls returned, and those whose result does not fit.
  defp check(program, {side, module, name, arity} = function) do
    literals = Generate.literals(program, function)

    returned =
      for {_, result, bounds} = signature <- Program.signatures(program, function),
          options = [seed: function, count: @count, literals: literals],
          {:ok, inputs} <- [Generate.arguments(program, {side, module}, signature, options)],
          arguments <- inputs,
          {:returned, value} <- [
            Runner.run(fn -> quietly(module, name, arguments) end, reductions: 200_000)
          ],
          do:
            {{module, name, arity}, arguments, value, {result, Form.scope(side, module, bounds)}}

    {length(returned),
     for(
       {mfa, arguments, value, type} <- returned,
       Member.of?(program, value, type) == false,
       do: {mfa, arguments, value}
     )}
  end

  # Some functions warn about deprecated arguments.
  defp quietly(module, name, arguments) do
    {:ok, silent} = StringIO.open("")
    Process.group_leader(self(), silent)
    apply(module, name, arguments)
  end
end
