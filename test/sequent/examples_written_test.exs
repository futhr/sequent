defmodule Sequent.ExamplesWrittenTest do
  use ExUnit.Case, async: true

  alias Sequent.Check
  alias Sequent.Peer
  alias Sequent.Program
  alias Sequent.Report
  alias Sequent.Test.Examples

  @moduletag :engine

  setup_all do
    {:ok, peer} = Peer.start(["_build/test/lib/sequent/ebin"])
    on_exit(fn -> Peer.stop(peer) end)
    program = Program.new(own: [Examples])

    # They are run in the second VM or in this one, with the same outcome.
    [there, here, never_run] =
      for opts <- [[peer: peer], [], [runs: 0]] do
        {:ok, answers} = Check.run(program_for(opts, program), [Examples], [{:jobs, 4} | opts])
        Map.new(answers, fn %{claim: {kind, {_, name, _}}} = answer -> {{name, kind}, answer} end)
      end

    %{program: program, there: there, here: here, never_run: never_run}
  end

  defp program_for([peer: _], program), do: program
  defp program_for(_, _), do: Program.new(own: [Examples])

  test "an example that breaks a promise is found, and shown as it is", context do
    for answers <- [context.there, context.here] do
      assert %{verdict: :refuted, example: %{arguments: [159_585]}} =
               answers[{:bad_rare, :ensures}]

      assert %{verdict: :refuted, example: example} = answers[{:bad_struct, :keeps_spec}]
      assert [%Examples{code: 700_098}] = example.arguments

      assert %{verdict: :refuted, example: %{arguments: [5_000_011]}} =
               answers[{:bad_private, :ensures}]
    end
  end

  test "without one, nothing is claimed about the inputs that were not found", context do
    for claim <- [:ensures, :never_raises, :keeps_spec] do
      answer = context.here[{:alone_rare, claim}]
      assert %{verdict: :unknown, kind: :empty_requires, runs: %{tried: 0}} = answer
      text = context.program |> Report.claim(answer) |> IO.iodata_to_binary()

      assert text =~
               "No input was found that passes the condition. If there is one, write it down as an @example."
    end
  end

  test "an example that is not accepted is a mistake, and nothing else is said", context do
    for answers <- [context.there, context.here],
        {{name, claim}, answer} <- answers,
        String.starts_with?("#{name}", "wrong_") do
      assert {name, claim, answer.verdict, answer.kind} == {name, claim, :unknown, :wrong_example}
      assert [line] = answer.detail
      source = File.read!("test/support/examples.ex") |> String.split("\n") |> Enum.at(line - 1)
      assert source =~ "@example #{name}("
    end

    assert Enum.count(context.here, fn {{name, _}, _} -> "#{name}" =~ "wrong_" end) == 10
  end

  test "the rest is not changed by examples", context do
    for answers <- [context.there, context.here, context.never_run],
        claim <- [:never_raises, :keeps_spec],
        do: assert(answers[{:fine_clauses, claim}].verdict == :proved)

    # When nothing is run, the examples are not either.
    assert context.never_run[{:wrong_type, :ensures}].verdict == :proved
  end

  test "it has to be a call of the function below" do
    for example <- ["other(1)", "f(1, 2)", "f", "4"] do
      code = """
      defmodule Sequent.Test.NoExample do
        use Sequent
        @example #{example}
        @spec f(integer()) :: integer()
        def f(x), do: x
      end
      """

      error = assert_raise CompileError, fn -> Code.compile_string(code, "lib/no.ex") end

      assert Exception.message(error) =~
               "lib/no.ex:3: @example is a call of the function below it"

      assert Exception.message(error) =~ "`@example f(a)`"
    end
  end
end
