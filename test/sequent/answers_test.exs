defmodule Sequent.AnswersTest do
  @moduledoc """
  What a reader sees, word by word. `test/fixtures/answers/shop.ex` has a claim for each kind of answer, and `shop.txt` next to it is
  what `mix sequent --all` prints about them.

  After a change of the wording, `UPDATE=1 mix test test/sequent/answers_test.exs` writes `shop.txt` again. Read the difference before
  you commit it.
  """
  use ExUnit.Case, async: true

  alias Sequent.Check
  alias Sequent.Message
  alias Sequent.Program
  alias Sequent.Report
  alias Sequent.Runner

  @moduletag :engine

  @source "test/fixtures/answers/shop.ex"
  @printed "test/fixtures/answers/shop.txt"

  setup_all do
    Code.put_compiler_option(:debug_info, true)
    modules = Code.compile_file(@source)

    program =
      Program.new(new: Enum.map(modules, &elem(&1, 1)), own: Enum.map(modules, &elem(&1, 0)))

    {:ok, answers} = Check.run(program, Program.modules(program, :new), jobs: 4)
    %{program: program, answers: answers}
  end

  test "there is one for each verdict and each kind", %{answers: answers} do
    verdicts = for answer <- answers, uniq: true, do: answer.verdict

    assert Enum.sort(verdicts) == [
             :proved,
             :proved_if,
             :proved_if_returns,
             :refuted,
             :unknown
           ]

    kinds = for %{verdict: :unknown} = answer <- answers, uniq: true, do: answer.kind

    # What makes an answer `:aborted` is in `Sequent.TroubleTest`, and what stops the whole command in `Sequent.CommandTest`.
    assert Enum.sort(kinds) == [
             :budget,
             :callee_requires,
             :empty_requires,
             :never_returns,
             :not_checkable,
             :open,
             :refuted_assumption,
             :unsupported,
             :wrong_example
           ]
  end

  test "they read as they are written down", %{program: program, answers: answers} do
    printed =
      IO.iodata_to_binary([
        Enum.map(answers, &Report.claim(program, &1)),
        Report.summary(answers)
      ])

    if System.get_env("UPDATE") == "1", do: File.write!(@printed, printed)
    assert printed == File.read!(@printed)
  end

  test "the examples in the specification are among them" do
    printed = String.replace(File.read!(@printed), "test/fixtures/answers/", "")
    spec = File.read!("docs/specs/SQ.09-developer-interface.md")
    [_, messages] = String.split(spec, "## Messages\n", parts: 2)
    [[_, examples] | _] = Regex.scan(~r/^```text\n(.*?)^```/ms, messages)

    for example <- String.split(examples, ~r/\n\n(?=\S)/) do
      assert plain(printed) =~ plain(example), "this is not what is printed:\n#{example}"
    end
  end

  # A shorter path moves the column to the right of it.
  defp plain(text), do: text |> String.replace(~r/ {2,}(?=\S+:\d+$)/m, "  ") |> String.trim()

  test "a printed call can be pasted, and does what is said", %{
    program: program,
    answers: answers
  } do
    calls =
      for %{verdict: :refuted, claim: {claim, _}} = answer when claim != :law <- answers do
        fields = program |> Report.json(answer) |> IO.iodata_to_binary() |> JSON.decode!()
        text = program |> Report.claim(answer) |> IO.iodata_to_binary()
        %{"call" => call, "outcome" => outcome} = fields["example"]
        assert text =~ call <> "\n"
        assert text =~ outcome <> "\n"
        assert outcome == outcome(call)
        call
      end

    assert length(calls) > 3
  end

  defp outcome(call),
    do:
      Message.outcome(Runner.run(fn -> call |> Code.eval_string() |> elem(0) end, describe: true))

  test "neither a name from inside nor raw data is shown", %{program: program, answers: answers} do
    for answer <- answers,
        text <- [
          Report.claim(program, answer),
          Report.explain(program, answer),
          Report.json(program, answer)
        ] do
      refute IO.iodata_to_binary(text) =~ ~r/\bx\d+\b|\bV\d|\{:|%Sequent|#Function|"sequent /
    end
  end

  @promises ~r/\b(verified|safe|safely|guaranteed?s?|score|certain|100 ?%)\b/i

  test "no message promises more than a proof does" do
    found =
      for file <- Path.wildcard("lib/**/*.ex"),
          text <- file |> File.read!() |> Code.string_to_quoted!() |> texts(),
          # An option of the proof checker.
          text != "--safe-mode=safe",
          text =~ @promises,
          do: {file, text}

    assert found == []
    refute File.read!(@printed) =~ @promises
  end

  # All texts in the code, without its documentation.
  defp texts({:@, _, [{name, _, _}]}) when name in [:moduledoc, :doc, :typedoc], do: []
  defp texts(text) when is_binary(text), do: [text]
  defp texts({form, _, arguments}), do: texts(form) ++ texts(arguments)
  defp texts({left, right}), do: texts(left) ++ texts(right)
  defp texts(list) when is_list(list), do: Enum.flat_map(list, &texts/1)
  defp texts(_), do: []
end
