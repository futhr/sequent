defmodule Sequent.Report do
  @moduledoc """
  Writes answers for people, or as one JSON object per line for programs.

  The first word of an entry says what it is. After it come the function and its place in the source, and below that
  what a reader needs: the call that shows a failure, what an answer leans on, or what was not understood.
  """

  alias Sequent.Against.Callers
  alias Sequent.Against.Changes
  alias Sequent.Answer
  alias Sequent.Current
  alias Sequent.Engine.Pinned
  alias Sequent.Explanation
  alias Sequent.Message
  alias Sequent.Modelled
  alias Sequent.Program
  alias Sequent.Settings
  alias Sequent.State
  alias Sequent.Types.Generic
  alias Sequent.Unhandled

  @typedoc "How an answer is called when two versions are compared."
  @type name :: :same | :same_if | :different | :open | :aborted

  # Entries are cut after this many parts or places.
  @most 3
  # These kinds of `unknown` say that a proof was looked for in vain.
  @stuck [:open, :budget, :not_checkable, :callee_requires]
  @width 61
  # A law with more lines than this is not shown in full.
  @longest_law 6

  # -- Two versions ------------------------------------------------------------------------------

  @private_example "It is private. Perhaps nothing in its module calls it like this."

  @doc """
  The word for an answer about two versions.

      iex> Sequent.Report.name(%Sequent.Answer{claim: {:same, {A, :b, 0}}, verdict: :refuted})
      :different
  """
  @spec name(Answer.t()) :: name()
  def name(%{verdict: :proved}), do: :same
  def name(%{verdict: :proved_if}), do: :same_if
  def name(%{verdict: :refuted}), do: :different
  def name(%{verdict: :aborted}), do: :aborted
  def name(_), do: :open

  @doc "The report on two versions: what differs first, then what is open, then what is the same under a condition."
  @spec against(Program.t(), Changes.t(), [Answer.t()]) :: iodata()
  def against(program, changes, answers) do
    named = Enum.group_by(answers, &name/1)

    entries =
      Enum.map(changes.removed, &removed(program, &1)) ++
        for(
          name <- [:different, :aborted, :open],
          answer <- named[name] || [],
          do: against_entry(program, name, answer)
        ) ++
        Enum.map(changes.unreadable, &unreadable/1) ++
        for(answer <- named[:same_if] || [], do: against_entry(program, :same_if, answer))

    [headline(changes, named), entries, footer(changes, named[:same] || [])]
  end

  defp headline(%{edited: [], removed: [], unreadable: []}, _), do: "No function was edited.\n"

  defp headline(changes, named) do
    counts =
      for name <- [:same, :same_if, :different, :open, :aborted],
          count = length(named[name] || []) + extra(name, changes),
          count > 0,
          do: "#{count} #{name}"

    edited = count(length(changes.edited), "function")
    removed = if changes.removed != [], do: ", #{length(changes.removed)} removed"
    [edited, " edited", removed || "", ": ", Enum.join(counts, ", "), "\n"]
  end

  defp extra(:different, changes), do: length(changes.removed)
  defp extra(:open, changes), do: length(changes.unreadable)
  defp extra(_, _), do: 0

  defp removed(program, {module, name, arity} = function) do
    [{meta, _, _, _} | _] = Program.clauses(program, {:old, module, name, arity})
    still_there? = Program.defined?(program, {:new, module, name, arity})

    entry(
      :different,
      Message.function(function),
      {Program.file(program, :old, module), meta[:line]},
      [if(still_there?, do: "is no longer public", else: "no longer exists")]
    )
  end

  defp unreadable(module),
    do:
      entry(:open, inspect(module), {nil, nil}, [
        "The module changed, and there is no Elixir code to read."
      ])

  defp against_entry(program, name, answer),
    do:
      entry(
        name,
        answer |> function() |> Message.function(),
        place(answer),
        against_lines(program, name, answer)
      )

  defp against_lines(program, :different, answer) do
    %{arguments: arguments, before: before, outcome: now} = answer.example

    [
      call(program, answer, arguments),
      "  before  " <> Message.outcome(before),
      "  now     " <> Message.outcome(now)
    ] ++ if(Callers.private?(program, function(answer)), do: [@private_example], else: [])
  end

  defp against_lines(_, :same_if, answer), do: conditions(answer)
  defp against_lines(_, :aborted, answer), do: [aborted(answer)]

  defp against_lines(program, :open, answer) do
    runs =
      case answer.runs do
        %{tried: tried} ->
          "Not a difference: #{count(tried, "input")} gave the same answer in both versions."

        nil ->
          "It was not run, because it has effects, or calls something that may have them."
      end

    [runs | up_to(answer)] ++ missing(program, answer)
  end

  defp footer(changes, same) do
    limited = Enum.count(same, &match?(%{detail: %{inputs: :spec}}, &1))
    by_callers = Enum.count(same, &match?(%{detail: %{inputs: :callers}}, &1))

    [
      if(limited > 0,
        do: ["\nFor #{limited} of the same, only inputs that both @specs allow were compared.\n"],
        else: []
      ),
      if(by_callers > 0,
        do: [
          "\n#{by_callers} of the same are private and were judged by the functions that call them.\n"
        ],
        else: []
      ),
      listed("The @spec changed: ", changes.specs),
      listed("Added: ", changes.added)
    ]
  end

  defp listed(_, []), do: []

  defp listed(title, functions),
    do: ["\n", title, Enum.map_join(functions, ", ", &Message.function/1), "\n"]

  # -- Claims about one version -------------------------------------------------------------------

  @doc """
  One answer about a law, a contract, or a claim that comes without being written. `accepted` is the reason for which the
  project lives with it.
  """
  @spec claim(Program.t(), Answer.t(), String.t() | nil) :: iodata()
  def claim(program, answer, accepted \\ nil) do
    lines = written(answer) ++ claim_lines(program, answer.verdict, answer)
    reason = if accepted, do: ["Accepted: #{accepted}"], else: []
    entry(answer.verdict, title(answer.claim, answer.except), place(answer), lines ++ reason)
  end

  @doc """
  All that is known about one claim: what the answer means, everything that it leans on or that is missing, and what to do next.
  """
  @spec explain(Program.t(), Answer.t(), String.t() | nil) :: iodata()
  def explain(program, answer, accepted \\ nil) do
    text =
      case answer.about do
        %{text: text} when is_binary(text) ->
          for line <- String.split(text, "\n"), do: "  " <> line

        _ ->
          []
      end

    reason = if accepted, do: ["Accepted: #{accepted}"], else: []

    meaning = [Explanation.meaning(answer)]
    details = details(program, answer)

    # A call that failed belongs to the text of the claim, which it completes.
    about =
      if answer.verdict == :refuted, do: details ++ meaning, else: meaning ++ details

    lines = Enum.concat([text, about, reason, Explanation.next(answer)])

    entry(answer.verdict, title(answer.claim, answer.except), place(answer), lines)
  end

  # Nothing is cut here.
  @all 1_000

  defp details(_, %{verdict: :proved} = answer) do
    case leans_on(answer) do
      [] -> []
      others -> ["The proof uses this, which is proved too:" | Enum.map(others, &("  " <> &1))]
    end
  end

  defp details(_, %{verdict: :proved_if} = answer), do: conditions(answer, @all)

  defp details(program, %{verdict: :proved_if_returns} = answer) do
    given = if answer.assumptions == [], do: [], else: conditions(answer, @all)
    given ++ sites(program, answer, @all)
  end

  defp details(program, %{verdict: :unknown, kind: kind} = answer) when kind in @stuck do
    stuck =
      case stuck_at(program, answer) do
        [] -> []
        lines -> Enum.concat(lines, ["The real code did not fail with it."])
      end

    runs(answer) ++
      up_to(answer) ++
      not_used(answer) ++
      missing(program, answer, @all) ++ stuck ++ sites(program, answer, @all)
  end

  defp details(program, answer), do: claim_lines(program, answer.verdict, answer)

  @doc """
  A claim in words.

      iex> Sequent.Report.title({:ensures, {Shop, :total, 1}})
      "Shop.total/1 keeps its @ensures"
      iex> Sequent.Report.title({:law, {Shop, :adds_up, 2}})
      "law adds_up in Shop"
      iex> Sequent.Report.title({:never_raises, {Shop, :price, 1}}, [KeyError, ArgumentError])
      "Shop.price/1 raises only KeyError or ArgumentError"
  """
  @spec title(Answer.claim(), [module()]) :: String.t()
  def title(claim, except \\ [])
  def title({:law, {module, name, _}}, _), do: "law #{name} in #{inspect(module)}"

  def title({:never_raises, function}, [_ | _] = except),
    do: "#{Message.function(function)} raises only #{Enum.map_join(except, " or ", &inspect/1)}"

  def title({kind, function}, _), do: "#{Message.function(function)} #{words(kind)}"

  defp words(:never_raises), do: "never raises"
  defp words(:keeps_spec), do: "keeps its @spec"
  defp words(:ensures), do: "keeps its @ensures"
  defp words(:law), do: "laws"

  # What was written, so that nobody has to look it up. The body of a long law is cut.
  defp written(%{verdict: :proved}), do: []

  defp written(%{about: %{text: text}}) when is_binary(text) do
    case text |> String.split("\n") |> Enum.split(@longest_law) do
      {lines, []} -> lines
      {lines, _} -> Enum.concat(lines, ["..."])
    end
    |> Enum.map(&("  " <> &1))
  end

  defp written(_), do: []

  defp claim_lines(_, :refuted, %{claim: {:law, _}} = answer) do
    %{arguments: arguments, outcome: outcome} = answer.example

    values =
      for {name, value} <- Enum.zip(answer.about.names, arguments),
          do: "  #{name} = #{Message.value(value)}"

    if values == [], do: [gives(outcome)], else: ["#{gives(outcome)} for" | values]
  end

  defp claim_lines(program, :refuted, %{example: %{judged: judged}} = answer),
    do: [
      "#{gives(judged)} for",
      "  " <> call(program, answer, answer.example.arguments),
      "    " <> Message.outcome(answer.example.outcome)
    ]

  defp claim_lines(program, :refuted, answer),
    do: [
      call(program, answer, answer.example.arguments),
      "  " <> Message.outcome(answer.example.outcome)
    ]

  defp claim_lines(_, :unknown, %{kind: :empty_requires} = answer) do
    case answer.runs do
      %{tried: 0} ->
        [
          "No input was found that passes the condition. If there is one, write it down as an @example."
        ]

      _ ->
        ["No input can pass the condition, so this says nothing."]
    end
  end

  defp claim_lines(_, :unknown, %{kind: :wrong_example, detail: lines}),
    do: [
      "The function does not accept its @example in line #{Enum.join(lines, ", ")}.",
      "The arguments have to fit the @spec and pass the @requires."
    ]

  defp claim_lines(_, :unknown, %{kind: :never_returns}),
    do: ["The function never returns, so this says nothing about a result."]

  defp claim_lines(_, :unknown, %{kind: :refuted_assumption, detail: refuted}),
    do: [
      "A proof was found, but it takes something for granted that is wrong:"
      | Enum.map(refuted, &"  #{Message.assumption(&1)}")
    ]

  defp claim_lines(_, :unknown, %{kind: :unsupported, detail: effect}),
    do: [
      "It was not run and not proved, because it uses #{part(effect)}.",
      "A contract or a law can only use pure functions."
    ]

  defp claim_lines(_, :proved, _), do: []
  defp claim_lines(_, :proved_if, answer), do: conditions(answer)
  defp claim_lines(_, :aborted, answer), do: [aborted(answer)]

  defp claim_lines(program, :proved_if_returns, answer),
    do: ["It holds whenever the call returns" <> if_what(answer, @most) | sites(program, answer)]

  # What to look at comes first. The rest is there because of it, or did not help.
  defp claim_lines(program, :unknown, %{kind: :callee_requires} = answer) do
    {broken, others} = Enum.split_with(answer.sites, &State.broken_contract?(&1.reason))

    calls =
      for %{reason: {_, function}} = site <- broken,
          uniq: true,
          do: "  #{Message.function(function)}#{located(program, site.at)}"

    ["A call may break a @requires:" | cut(calls, @most)] ++
      claim_lines(program, :unknown, %{answer | kind: :open, sites: others})
  end

  defp claim_lines(program, :unknown, answer) do
    runs(answer) ++
      up_to(answer) ++
      not_used(answer) ++
      missing(program, answer) ++ stuck(program, answer) ++ sites(program, answer)
  end

  defp runs(%{runs: %{tried: tried, returned: 0} = runs}) when tried > 0 do
    none = "It was run with #{count(tried, "input")}, and none of these calls returned."
    [none | stopped(runs)]
  end

  defp runs(%{runs: %{tried: tried, returned: tried}}) when tried > 0,
    do: ["Not a failure: #{count(tried, "input")} passed."]

  defp runs(%{runs: %{tried: tried, returned: returned} = runs}) when tried > 0 do
    raised = tried - returned - Map.get(runs, :stopped, 0)

    raised =
      if raised > 0, do: ["With #{count(raised, "other input")} the call raised."], else: []

    ["Not a failure: #{count(returned, "input")} passed." | raised ++ stopped(runs)]
  end

  defp runs(_), do: []

  defp stopped(%{stopped: 1}),
    do: ["1 call was stopped. It took too many steps or too much memory."]

  defp stopped(%{stopped: calls}) when calls > 0,
    do: ["#{calls} calls were stopped. They took too many steps or too much memory."]

  defp stopped(_), do: []

  # The engine sees a way to fail here, because it knows less than the VM. When there are parts that it does not know, then those are
  # what matters, and any case would do.
  defp stuck(_, %{unknowns: [_ | _]}), do: []
  defp stuck(program, answer), do: stuck_at(program, answer)

  defp stuck_at(_, %{stuck_at: nil}), do: []

  defp stuck_at(program, answer) do
    values = for line <- values(program, answer), do: "  " <> line
    ["The proof is stuck on a case such as" | values]
  end

  # The arguments of a function as a call, and those of a law by name.
  defp values(_, %{claim: {:law, _}} = answer) do
    for {name, value} <- Enum.zip(answer.about.names, answer.stuck_at),
        do: "#{name} = #{Message.value(value)}"
  end

  defp values(program, answer), do: [call(program, answer, answer.stuck_at)]

  # Runs say something about some lists, and this about all short ones.
  defp up_to(%{up_to: nil}), do: []

  defp up_to(%{up_to: length, claim: {:same, _}}),
    do: ["Proved to be the same as long as no list has more than #{length} elements."]

  defp up_to(%{up_to: length}),
    do: ["Proved as long as no list has more than #{length} elements."]

  defp not_used(%{detail: {:not_used, names}}) do
    for name <- names do
      "The law #{name} was of no use here: it has no call of a recursive function that mentions all of its variables."
    end
  end

  defp not_used(_), do: []

  defp part({_, _, _} = function), do: Message.function(function)
  defp part(:function), do: "a function whose code is not known"
  defp part(other), do: Message.part(other)

  defp gives({:returned, value}) when is_boolean(value), do: "is #{value}"
  defp gives({:returned, value}), do: "is not true but #{Message.value(value)}"
  defp gives({:raised, text}), do: "raises #{text}"
  defp gives({:raised, :error, text}) when is_binary(text), do: "raises #{text}"
  defp gives(outcome), do: Message.outcome(outcome)

  @doc """
  With what the proofs were found, if there are any.

      iex> proved = %Sequent.Answer{claim: {:law, {Shop, :adds_up, 2}}, verdict: :proved}
      iex> {Sequent.Report.engines([proved]), Sequent.Report.engines([])}
      {"\\nProofs by cvc5 1.5.0, each checked by Ethos 0.3.0\\n", ""}
  """
  @spec engines([Answer.t()]) :: String.t()
  def engines(answers) do
    if Enum.any?(answers, &(&1.verdict in [:proved, :proved_if, :proved_if_returns])),
      do:
        "\nProofs by cvc5 #{Pinned.version(:cvc5)}, each checked by Ethos #{Pinned.version(:ethos)}\n",
      else: ""
  end

  @doc "Modules that were written in Elixir and cannot be read."
  @spec unread([Current.unread()]) :: iodata()
  def unread(modules) do
    for {module, file, problem} <- modules do
      {why, next} = why_unread(problem)

      entry(:unknown, inspect(module), {file, nil}, [
        why,
        "Nothing can be said about it, and a contract or a law in it is not seen.",
        "Next: " <> next
      ])
    end
  end

  defp why_unread(:no_debug_info),
    do:
      {"The compiled module does not hold its code.",
       "compile it with `debug_info: true`. Look for `debug_info` in `elixirc_options` of mix.exs and in `@compile`."}

  defp why_unread(:transformed),
    do:
      {"A parse transform changes the code after Elixir has read it.",
       "keep what you want to check in a module without `:parse_transform`."}

  defp why_unread(_),
    do:
      {"The compiled module holds its code in a form that this version of Sequent does not know.",
       "look for a newer version of Sequent, or compile with an older one of Elixir."}

  @doc "How many answers are accepted without a proof."
  @spec accepted(non_neg_integer()) :: iodata()
  def accepted(0), do: []
  def accepted(count), do: "\nAccepted in #{Settings.file_name()}: #{count}\n"

  @doc "The line above what is said after a change, with the names of the files."
  @spec changed([Path.t()], Time.t()) :: iodata()
  def changed(files, time) do
    {shown, rest} = Enum.split(files, @most)
    more = if rest == [], do: "", else: " and #{length(rest)} more"
    ["\n#{Time.to_string(time)}  #{Enum.join(shown, ", ")}#{more} changed\n"]
  end

  @doc "The line below it. `time` is what it took, in milliseconds."
  @spec waiting(non_neg_integer()) :: iodata()
  def waiting(time), do: "\nDone in #{time} ms. Waiting for the next change, until Ctrl+C.\n"

  @doc """
  The functions that proofs read in place of others, and whether both gave the same.

      iex> entry = %{function: {Geo, :distance, 2}, model: {GeoModel, :distance, 2}, line: 3}
      iex> [{entry, {:agree, 400}}] |> Sequent.Report.models() |> IO.iodata_to_binary() |> String.trim() |> String.split("\\n")
      [
        "Models from .sequent.exs:",
        "  Geo.distance/2 behaves like its model GeoModel.distance/2",
        "    Both gave the same for 400 random inputs."
      ]
  """
  @spec models([{Modelled.entry(), Modelled.found()}]) :: iodata()
  def models([]), do: []

  def models(models) do
    entries =
      for {%{function: function, model: model, line: line}, found} <- models do
        title = Message.assumption({:model, function, model})

        case found do
          {:differ, example} ->
            entry(:refuted, title, {Settings.file_name(), line}, [
              "  #{Message.call(function, example.arguments)}",
              "    #{Message.outcome(example.outcome)}",
              "  #{Message.call(model, example.arguments)}",
              "    #{Message.outcome(example.before)}",
              "Nothing leans on this model until that is repaired."
            ])

          {:agree, runs} ->
            ["  ", title, "\n    Both gave the same for #{runs} random inputs.\n"]

          {:not_run, nil} ->
            ["  ", title, "\n    They were not compared, because no arguments could be made.\n"]

          {:not_run, what} ->
            [
              ["  ", title, "\n    They were not compared. Running "],
              [Message.part({:call, what}), " can do more than give a result.\n"]
            ]
        end
      end

    ["\nModels from ", Settings.file_name(), ":\n", entries]
  end

  @doc "How many answers were not shown, because they are the same as before."
  @spec as_before(non_neg_integer()) :: iodata()
  def as_before(0), do: []
  def as_before(count), do: "\n#{count(count, "answer")} as before\n"

  @doc "Entries of the settings that are not needed any more."
  @spec stale([{Settings.entry(), :proved | :gone}]) :: iodata()
  def stale([]), do: []

  def stale(entries) do
    lines =
      for {%{claim: claim, line: line}, problem} <- entries do
        why = if problem == :proved, do: "is proved now", else: "does not exist"
        ["  ", Settings.file_name(), ":#{line}  #{title(claim)}: this #{why}\n"]
      end

    ["\nNot needed any more, so take it out:\n", lines]
  end

  @doc "The same for JSON: the claim, the line, and `proved` or `gone`."
  @spec not_needed({Settings.entry(), :proved | :gone}) :: map()
  def not_needed({%{claim: {kind, function}, line: line}, problem}) do
    %{
      claim: kind,
      function: Message.function(function),
      file: Settings.file_name(),
      line: line,
      because: problem
    }
  end

  @doc "Callers of functions with `@requires` that nothing was asked about."
  @spec unchecked([{mfa(), mfa()}]) :: iodata()
  def unchecked([]), do: []

  def unchecked(calls) do
    lines =
      for {callee, callers} <- Enum.group_by(calls, &elem(&1, 1), &elem(&1, 0)) do
        names =
          callers
          |> Enum.map(&Message.function/1)
          |> cut(@most)
          |> Enum.map_join(", ", &String.trim/1)

        ["  ", Message.function(callee), " from ", names, "\n"]
      end

    ["\nNot checked: whether these calls keep a @requires.\n", lines]
  end

  @doc """
  Calls whose caller has no clause for something that can come back, and errors that get lost.

      iex> late = %{text: "{:error, :late}", by: :code, from: {Depot, :fetch, 1}, file: "lib/depot.ex", line: 30}
      iex> place = %{kind: :missing, function: {Shop, :show, 1}, form: :case, file: "lib/shop.ex", line: 12, results: [late]}
      iex> [place] |> Sequent.Report.unhandled() |> IO.iodata_to_binary() |> String.trim() |> String.split("\\n")
      [
        "No clause takes this, and it can come back (experimental):",
        "  Shop.show/1, in the `case` at lib/shop.ex:12",
        "    {:error, :late}   Depot.fetch/1 returns it at lib/depot.ex:30"
      ]
  """
  @spec unhandled([Unhandled.t()]) :: iodata()
  def unhandled(places) do
    for kind <- [:missing, :promised, :lost],
        [_ | _] = here <- [Enum.filter(places, &(&1.kind == kind))],
        do: [
          "\n",
          unhandled_title(kind),
          " (experimental):\n",
          Enum.map(here, &unhandled_place/1)
        ]
  end

  defp unhandled_title(:missing), do: "No clause takes this, and it can come back"

  defp unhandled_title(:promised),
    do: "No clause takes this. A @spec lists it, but the code never returns it"

  defp unhandled_title(:lost), do: "Only the last clause takes this error, and the reason is lost"

  defp unhandled_place(place) do
    width = place.results |> Enum.map(&String.length(&1.text)) |> Enum.max()
    form = if place.form == :case, do: "the `case`", else: "the `else` for the step"

    results =
      for result <- place.results,
          do: ["    ", String.pad_trailing(result.text, width), "   ", source(result), "\n"]

    ["  ", Message.function(place.function), ", in ", form, " at ", located(place), "\n", results]
  end

  defp source(%{by: :code, file: nil, from: from}), do: "#{Message.function(from)} returns it"

  defp source(%{by: :code, from: from} = result),
    do: "#{Message.function(from)} returns it at #{located(result)}"

  defp source(%{from: from}), do: "the @spec of #{Message.function(from)} lists it"
  defp located(%{file: file, line: line}), do: "#{file}:#{line}"

  @doc "The numbers at the end, and what stood in the way most often."
  @spec summary([Answer.t()]) :: iodata()
  def summary([]), do: "Nothing to check: no public function has a @spec.\n"

  def summary(answers) do
    by_claim = Enum.group_by(answers, &elem(&1.claim, 0))

    tables =
      for claim <- [:law, :ensures, :never_raises, :keeps_spec], answers = by_claim[claim] do
        counts = Enum.frequencies_by(answers, & &1.verdict)

        shown =
          for verdict <- [:proved, :proved_if, :proved_if_returns, :refuted, :unknown, :aborted],
              count = counts[verdict],
              do: "#{count} #{verdict}"

        [String.pad_trailing(words(claim), 20), Enum.join(shown, ", "), "\n"]
      end

    parts =
      answers
      |> Enum.filter(&(&1.verdict == :unknown))
      |> Enum.flat_map(fn answer -> answer.unknowns |> Enum.map(& &1.what) |> Enum.uniq() end)
      |> Enum.frequencies()
      |> Enum.sort_by(fn {what, count} -> {-count, Message.part(what)} end)
      |> Enum.take(10)
      |> Enum.map(fn {what, count} ->
        [
          "  ",
          count |> Integer.to_string() |> String.pad_leading(4),
          "  ",
          Message.part(what),
          "\n"
        ]
      end)

    [
      "\n",
      tables,
      if(parts == [], do: [], else: ["\nNot understood, and part of an unknown:\n", parts])
    ]
  end

  # -- Parts of an entry -------------------------------------------------------------------------

  defp entry(word, title, place, lines) do
    head = "#{String.pad_trailing("#{word}", 10)} #{title}"

    [
      IO.iodata_to_binary([String.pad_trailing(head, @width), " ", position(place)])
      |> String.trim_trailing()
      |> then(&["\n", &1]),
      "\n",
      Enum.map(lines, &["  ", &1, "\n"])
    ]
  end

  defp position({nil, _}), do: ""
  defp position({file, nil}), do: file
  defp position({file, line}), do: "#{file}:#{line}"

  defp place(answer), do: {answer.file, answer.line}
  defp function(answer), do: elem(answer.claim, 1)

  defp call(program, answer, arguments) do
    {module, name, arity} = function = function(answer)
    private? = not MapSet.member?(Program.exports(program, :new, module), {name, arity})
    Message.call(function, arguments) <> if(private?, do: "   # private", else: "")
  end

  defp conditions(answer, most \\ @most) do
    [first | rest] = answer.assumptions |> Enum.map(&Message.assumption/1) |> Enum.uniq()
    ["if " <> first | Enum.map(cut(rest, most), &("and " <> &1))]
  end

  # What else has a proof, without which this one would not be there. That a function leans on smaller calls of itself is how a proof
  # by induction works, and no news.
  defp leans_on(%{claim: {_, own}} = answer) do
    for lean <- answer.leans_on, elem(lean, 1) != own, uniq: true, do: Message.assumption(lean)
  end

  defp if_what(%{assumptions: []}, _), do: "."

  defp if_what(answer, most),
    do: ", " <> (answer |> conditions(most) |> Enum.map_join(" ", &String.trim/1)) <> "."

  defp aborted(%{kind: :guard}),
    do: "The prover did not answer in time. This can happen on a busy machine."

  defp aborted(%{detail: detail}), do: Message.failure(detail)

  defp missing(program, answer, most \\ @most) do
    parts =
      answer.unknowns
      |> Enum.group_by(& &1.what, & &1.at)
      |> Enum.sort_by(fn {_, places} -> {-length(places), hd(places).line} end)
      |> Enum.map(fn {what, [at | _]} -> "  #{Message.part(what)}#{located(program, at)}" end)

    reason(answer, parts) ++ cut(parts, most)
  end

  defp reason(%{kind: :budget}, []), do: ["The proof was not found within its limits."]

  defp reason(%{kind: :budget}, _),
    do: ["The proof was not found within its limits. It may need to know more about:"]

  defp reason(%{kind: :not_checkable, detail: types}, parts) do
    names = for type <- types, uniq: true, do: "  " <> Generic.type_text({type, nil})
    more = if parts == [], do: [], else: ["It may also need to know more about:"]

    ["This part of the result type cannot be checked for this code:" | cut(names, @most)] ++
      more
  end

  defp reason(_, []), do: ["No proof was found, although every part of the code is understood."]
  defp reason(_, _), do: ["The proof may need to know more about:"]

  defp sites(program, answer, most \\ @most) do
    sites =
      for site <- answer.sites, do: "  #{Message.site(site.reason)}#{located(program, site.at)}"

    if sites == [], do: [], else: ["It may not return, because" | cut(Enum.uniq(sites), most)]
  end

  defp located(_, %{line: nil}), do: ""

  defp located(program, at) do
    case Program.file(program, at.side, at.module) do
      nil -> ""
      file -> " at #{file}:#{at.line}#{if at.side == :old, do: " before the edit"}"
    end
  end

  defp cut(lines, most) do
    case Enum.split(lines, most) do
      {lines, []} -> lines
      {lines, rest} -> Enum.concat(lines, ["  and #{length(rest)} more"])
    end
  end

  defp count(1, word), do: "1 #{word}"
  defp count(number, word), do: "#{number} #{word}s"

  # -- JSON --------------------------------------------------------------------------------------

  @doc "One answer as a JSON object, on a line of its own. `accepted` is the reason for which the project lives with it."
  @spec json(Program.t(), Answer.t(), String.t() | nil) :: iodata()
  def json(program, answer, accepted \\ nil) do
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
      message: if(answer.verdict == :aborted, do: aborted(answer)),
      assumptions: answer.assumptions |> Enum.map(&Message.assumption/1) |> Enum.uniq(),
      leans_on: leans_on(answer),
      sites:
        for(site <- answer.sites, do: located_part(program, Message.site(site.reason), site.at)),
      unknowns:
        for(part <- answer.unknowns, do: located_part(program, Message.part(part.what), part.at))
    }

    [JSON.encode_to_iodata!(fields), "\n"]
  end

  @doc "A place with a missing clause or a lost error as a JSON object, on a line of its own."
  @spec json_unhandled(Unhandled.t()) :: iodata()
  def json_unhandled(place) do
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

    [JSON.encode_to_iodata!(fields), "\n"]
  end

  @doc "A function with a model as a JSON object, on a line of its own."
  @spec json_model({Modelled.entry(), Modelled.found()}) :: iodata()
  def json_model({%{function: function, model: model, line: line}, found}) do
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

    [JSON.encode_to_iodata!(fields), "\n"]
  end

  @doc "A module that cannot be read as a JSON object, on a line of its own."
  @spec json_unread(Current.unread()) :: iodata()
  def json_unread({module, file, problem}) do
    {why, _} = why_unread(problem)

    fields = %{
      claim: :readable,
      module: inspect(module),
      verdict: :unknown,
      kind: :unsupported,
      file: file,
      message: why
    }

    [JSON.encode_to_iodata!(fields), "\n"]
  end

  @doc """
  The last JSON object of a run. It counts the verdicts, and says with what they were found.
  """
  @spec json_run(map(), [Answer.t()]) :: iodata()
  def json_run(about, answers) do
    fields = %{
      claim: :run,
      verdicts: Enum.frequencies_by(answers, & &1.verdict),
      sequent: :sequent |> Application.spec(:vsn) |> to_string(),
      elixir: System.version(),
      otp: System.otp_release(),
      engine: "cvc5 #{Pinned.version(:cvc5)}",
      checker: "ethos #{Pinned.version(:ethos)}"
    }

    [about |> Map.merge(fields) |> JSON.encode_to_iodata!(), "\n"]
  end

  @doc "The only JSON object of a run that could not be done."
  @spec json_stopped(atom(), iodata()) :: iodata()
  def json_stopped(kind, message) do
    fields = %{
      claim: :run,
      verdict: :aborted,
      kind: kind,
      message: IO.iodata_to_binary(message),
      exit_code: 3
    }

    [JSON.encode_to_iodata!(fields), "\n"]
  end

  @doc "What changed besides edited functions, as JSON objects in the form of answers."
  @spec json_changes(Program.t(), Changes.t()) :: iodata()
  def json_changes(program, changes) do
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

    for fields <- removed ++ unreadable, do: [JSON.encode_to_iodata!(fields), "\n"]
  end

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
