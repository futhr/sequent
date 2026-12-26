defmodule Sequent.MessageTest do
  @moduledoc """
  Everything that can stand in an answer has words of its own. What has none would be shown as raw data.
  """
  use ExUnit.Case, async: true

  alias Sequent.Message
  alias Sequent.Program
  alias Sequent.Report
  alias Sequent.State
  alias Sequent.Sweep

  @moduletag :engine

  # Modules of all sorts: numbers, texts, dates, processes, files, macros.
  @modules [URI, Calendar.ISO, OptionParser, Access, Exception, File, GenServer, Code, Registry]

  test "no answer about the standard library shows raw data" do
    program = Program.new(own: @modules)
    functions = Sweep.functions(program, @modules)
    {:ok, answers} = Sweep.run(program, functions, runs: 0, steps: 1_000)

    texts =
      for answer <- answers,
          text <-
            Enum.map(answer.sites, &Message.site(&1.reason)) ++
              Enum.map(answer.unknowns, &Message.part(&1.what)) ++
              Enum.map(answer.assumptions, &Message.assumption/1),
          uniq: true,
          do: text

    assert length(texts) > 200
    assert [] == Enum.filter(texts, &(&1 =~ ~r/\{:|%\{|\[:|#Function|^:[a-z_]+$/))

    # Nor does anything show the names that the questions to the engine use, such as `x12` or `(I 3)`.
    for answer <- answers, form <- [&Report.claim/2, &Report.explain/2, &Report.json/2] do
      text = program |> form.(answer) |> IO.iodata_to_binary()
      refute text =~ ~r/\bx\d+\b|\b[fgc]\d+\b|\([A-Z] -?\d|%Sequent|:erlang\.apply/, text
      assert String.valid?(text)
    end
  end

  test "each way to fail has words" do
    for {reason, words} <- [
          {{:unknown, :receive}, "a message from `receive` may raise"},
          {{:unknown, {:struct, URI}}, "the defaults of URI may raise"},
          {{:raises, {Card, :issue, 1}}, "Card.issue/1 raises"},
          {{:callee_requires, {Card, :issue, 1}}, "the @requires of Card.issue/1 may not hold"},
          {{:bad_argument, {:erlang, :byte_size, 1}},
           "byte_size/1 gets an argument that it does not accept"},
          {{:no_clause, :case}, "no clause of `case` matches"},
          {{:arithmetic, :+}, "`+` gets something that is not a number"},
          {{:arithmetic, :/}, "`/` gets something that is not a number, or divides by zero"},
          {{:no_key, {:known, :price}}, "the key :price is missing"},
          {{:not_a_struct, URI}, "a value is not a URI"},
          {{:throw, :term}, "`throw` is reached"},
          {{:not_handled, :error, :term}, "an error is not handled by any clause"}
        ],
        do: assert(reason |> State.plain_reason() |> Message.site() == words)
  end

  test "each outcome of a call has words" do
    assert Message.outcome({:raised, :throw, ":out"}) == "threw :out"
    assert Message.outcome({:raised, :exit, ":normal"}) == "exited with :normal"
    assert Message.outcome(:limit) == "used too much memory or too many steps"
  end

  # The source is where a reader looks for the name.
  test "functions have the names that the compiler replaced" do
    for {{name, arity}, {module, written, arity_there} = function} <- Message.written_as() do
      # `elem/2` counts from 0, so it is found only when the position is a number.
      arguments = List.duplicate(1, arity)
      {back, back_name, _, _} = :elixir_rewrite.erl_to_ex(:erlang, name, arguments)
      replaced = :elixir_rewrite.inline(module, written, arity_there)

      assert {back, back_name} == {module, written} or replaced == {:erlang, name},
             "#{name}/#{arity} is not what the compiler makes of #{inspect(function)}"

      Code.ensure_loaded!(module)
      assert function_exported?(module, written, arity_there)
    end

    assert Message.function({:erlang, :self, 0}) == "self/0"
    assert Message.function({:erlang, :++, 2}) == "++/2"
  end
end
