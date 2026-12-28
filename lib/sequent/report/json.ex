defmodule Sequent.Report.JSON do
  @moduledoc """
  Encodes the output of `mix sequent --format json` as newline-delimited JSON.

  Each claim occupies one line. The final object summarizes the run. If setup
  fails, a single object reports the cause and exit code.
  """

  alias Sequent.Against.Changes
  alias Sequent.Answer
  alias Sequent.Current
  alias Sequent.Engine.Pinned
  alias Sequent.Message
  alias Sequent.Modelled
  alias Sequent.Program
  alias Sequent.Settings
  alias Sequent.Types.Generic
  alias Sequent.Unhandled

  @doc "Encodes one claim. `accepted` gives the project’s reason for accepting an unresolved claim."
  @spec claim(Program.t(), Answer.t(), String.t() | nil) :: iodata()
  def claim(program, answer, accepted \\ nil) do
    {claim, function} = answer.claim

    fields = %{
      claim: claim,
      function: Message.function(function),
      text: if(answer.about, do: answer.about.text),
      verdict: answer.verdict,
      kind: answer.kind,
      except: Enum.map(answer.except, &inspect/1),
      accepted: accepted,
      file: answer.file,
      line: answer.line,
      inputs: if(match?(%{inputs: _}, answer.detail), do: answer.detail.inputs),
      example: example(function, answer.example),
      stuck_at: if(answer.stuck_at, do: Message.call(function, answer.stuck_at)),
      runs: answer.runs,
      up_to: answer.up_to,
      not_checked:
        if(answer.kind == :not_checkable,
          do: Enum.map(answer.detail, &Generic.type_text({&1, nil}))
        ),
      message: if(answer.verdict == :aborted, do: Message.aborted(answer)),
      assumptions: answer.assumptions |> Enum.map(&Message.assumption/1) |> Enum.uniq(),
      leans_on: Message.leans_on(answer),
      sites:
        for(site <- answer.sites, do: located_part(program, Message.site(site.reason), site.at)),
      unknowns:
        for(part <- answer.unknowns, do: located_part(program, Message.part(part.what), part.at))
    }

    fields |> with_tactic(answer) |> line()
  end

  defp with_tactic(fields, %{verdict: v, about: %{tactic: tactic}})
       when v in [:proved, :proved_if],
       do: Map.put(fields, :tactic, inspect(tactic))

  defp with_tactic(fields, _), do: fields

  @doc "A place with a missing clause or a lost error as a JSON object, on a line of its own."
  @spec unhandled(Unhandled.t()) :: iodata()
  def unhandled(place) do
    names = %{missing: :missing_answer, promised: :promised_answer, lost: :lost_error}

    results =
      for result <- place.results do
        %{
          result: result.text,
          from: Message.function(result.from),
          says: if(result.by == :code, do: :code, else: :spec),
          file: result.file,
          line: if(result.by == :code and result.file, do: result.line)
        }
      end

    fields = %{
      claim: :handles_every_answer,
      kind: Map.fetch!(names, place.kind),
      experimental: true,
      function: Message.function(place.function),
      form: place.form,
      file: place.file,
      line: place.line,
      results: results
    }

    line(fields)
  end

  @doc "A function with a model as a JSON object, on a line of its own."
  @spec model({Modelled.entry(), Modelled.found()}) :: iodata()
  def model({%{function: function, model: model, line: line}, found}) do
    {result, runs, example} =
      case found do
        {:agree, runs} -> {:agree, runs, nil}
        {:differ, example} -> {:differ, nil, example}
        {:not_run, _} -> {:not_run, nil, nil}
      end

    fields = %{
      claim: :model,
      function: Message.function(function),
      model: Message.function(model),
      result: result,
      runs: runs,
      example:
        if(example,
          do: %{
            call: Message.call(function, example.arguments),
            outcome: Message.outcome(example.outcome),
            model: Message.outcome(example.before)
          }
        ),
      file: Settings.file_name(),
      line: line
    }

    line(fields)
  end

  @doc "A module that cannot be read as a JSON object, on a line of its own."
  @spec unread(Current.unread()) :: iodata()
  def unread({module, file, problem}) do
    {why, _} = Message.why_unread(problem)

    fields = %{
      claim: :readable,
      module: inspect(module),
      verdict: :unknown,
      kind: :unsupported,
      file: file,
      message: why
    }

    line(fields)
  end

  @doc """
  Summarizes verdicts and records the versions used for this run.
  """
  @spec summary(map(), [Answer.t()]) :: iodata()
  def summary(about, answers) do
    fields = %{
      claim: :run,
      verdicts: Enum.frequencies_by(answers, & &1.verdict),
      sequent: :sequent |> Application.spec(:vsn) |> to_string(),
      elixir: System.version(),
      otp: System.otp_release(),
      engine: "cvc5 #{Pinned.version(:cvc5)}",
      checker: "ethos #{Pinned.version(:ethos)}"
    }

    line(Map.merge(about, fields))
  end

  @doc "Encodes the reason a run stopped before it could report any claims."
  @spec stopped(atom(), iodata()) :: iodata()
  def stopped(kind, message) do
    fields = %{
      claim: :run,
      verdict: :aborted,
      kind: kind,
      message: IO.iodata_to_binary(message),
      exit_code: 3
    }

    line(fields)
  end

  @doc "What changed besides edited functions, as JSON objects in the form of answers."
  @spec changes(Program.t(), Changes.t()) :: iodata()
  def changes(program, changes) do
    removed =
      for {module, _, _} = function <- changes.removed,
          do: %{
            claim: :same,
            function: Message.function(function),
            verdict: :refuted,
            kind: :removed,
            file: Program.file(program, :old, module)
          }

    unreadable =
      for module <- changes.unreadable,
          do: %{claim: :same, module: inspect(module), verdict: :unknown, kind: :unreadable}

    for fields <- removed ++ unreadable, do: line(fields)
  end

  defp line(fields), do: [JSON.encode_to_iodata!(fields), "\n"]

  defp example(_, nil), do: nil

  defp example(function, example) do
    example
    |> Map.take([:before, :outcome])
    |> Map.new(fn {key, outcome} -> {key, Message.outcome(outcome)} end)
    |> Map.put(:call, Message.call(function, example.arguments))
  end

  defp located_part(program, text, at) do
    %{text: text, side: at.side, file: Program.file(program, at.side, at.module), line: at.line}
  end
end
