defmodule Sequent.Settings do
  @moduledoc """
  Reads `.sequent.exs`, the file in which a project says which answers it can live with.

      [
        allow: [:proved_if],
        accept: [
          {Knapsack, :pick, 2, :ensures, "needs a fact about sorted input, see issue 12"}
        ]
      ]

  `allow:` takes the same words as `--allow` of `mix sequent`, and holds for every answer. `accept:` is about one claim each. An
  entry has the module, the name, the arity, the claim, and a reason. The claim is one of `:law`, `:ensures`, `:never_raises`
  and `:keeps_spec`.

  A claim that is refuted cannot be accepted. An entry that is not needed any more is reported, so the list does not grow old.

  The file is data. It is read, and never run.
  """

  # The names in this file are those of the project.
  # credo:disable-for-this-file Credo.Check.Warning.UnsafeToAtom

  alias Sequent.Answer

  @file_name ".sequent.exs"
  @claims [:law, :ensures, :never_raises, :keeps_spec]
  @allowable [:proved_if, :proved_if_returns, :unknown, :open, :same_if]
  @acceptable [:proved_if, :proved_if_returns, :unknown]

  defstruct allow: [], accept: []

  @typedoc "A claim that is accepted without a proof, why, and the line that says so."
  @type entry :: %{claim: Answer.claim(), reason: String.t(), line: pos_integer()}

  @type t :: %__MODULE__{allow: [String.t()], accept: [entry()]}

  @doc "The name of the file."
  @spec file_name() :: String.t()
  def file_name, do: @file_name

  @doc "Reads the file in a folder. Without a file nothing is allowed or accepted."
  @spec read(Path.t()) :: {:ok, t()} | {:error, String.t()}
  def read(folder) do
    case folder |> Path.join(@file_name) |> File.read() do
      {:ok, text} -> parse(text)
      {:error, :enoent} -> {:ok, %__MODULE__{}}
      {:error, reason} -> {:error, "#{@file_name} cannot be read: #{:file.format_error(reason)}."}
    end
  end

  @doc """
  Reads the text of such a file.

      iex> {:ok, settings} = Sequent.Settings.parse(~s([accept: [{Shop, :total, 1, :never_raises, "being rewritten"}]]))
      iex> settings.accept
      [%{claim: {:never_raises, {Shop, :total, 1}}, reason: "being rewritten", line: 1}]
      iex> Sequent.Settings.parse("[allow: System.halt()]")
      {:error, ".sequent.exs:1: this is code. The file holds only values, because it is read and never run."}
  """
  @spec parse(String.t()) :: {:ok, t()} | {:error, String.t()}
  def parse(text) do
    case Code.string_to_quoted(text, file: @file_name, emit_warnings: false) do
      {:ok, quoted} ->
        {:ok, settings(quoted)}

      {:error, {meta, message, token}} ->
        message = if is_tuple(message), do: Tuple.to_list(message), else: message
        {:error, "#{place(meta[:line])}: #{String.trim(IO.iodata_to_binary([message, token]))}"}
    end
  catch
    {:sequent_settings, line, message} -> {:error, "#{place(line)}: #{message}"}
  end

  defp place(line), do: "#{@file_name}:#{line || 1}"

  defp settings({:__block__, _, []}), do: %__MODULE__{}

  defp settings(quoted) do
    if not (is_list(quoted) and Enum.all?(quoted, &match?({key, _} when is_atom(key), &1))) do
      _ = literal(quoted)
      wrong(quoted, "the file holds a list with `allow:` and `accept:`.")
    end

    for {key, value} <- quoted, reduce: %__MODULE__{} do
      settings ->
        case key do
          :allow ->
            %{settings | allow: settings.allow ++ allowed(value)}

          :accept ->
            %{settings | accept: settings.accept ++ accepted(value)}

          other ->
            wrong(value, "there is no setting `#{other}:`. There are `allow:` and `accept:`.")
        end
    end
  end

  defp allowed(value) do
    words = literal(value)

    if not is_list(words) or words -- @allowable != [],
      do: wrong(value, "`allow:` is a list of #{listed(@allowable)}.")

    Enum.map(words, &Atom.to_string/1)
  end

  defp accepted(entries) when is_list(entries), do: Enum.map(entries, &entry/1)

  defp accepted(other) do
    _ = literal(other)
    no_entry(other)
  end

  defp entry(quoted) do
    case literal(quoted) do
      {module, name, arity, claim, reason}
      when is_atom(module) and is_atom(name) and is_integer(arity) and claim in @claims and
             is_binary(reason) ->
        if String.trim(reason) == "", do: wrong(quoted, "this entry needs a reason.")
        %{claim: {claim, {module, name, arity}}, reason: reason, line: line(quoted) || 1}

      _ ->
        no_entry(quoted)
    end
  end

  @spec no_entry(Macro.t()) :: no_return()
  defp no_entry(quoted) do
    wrong(
      quoted,
      "an entry of `accept:` is `{Module, :name, arity, claim, \"reason\"}`, and the claim is one of #{listed(@claims)}."
    )
  end

  defp listed(words), do: Enum.map_join(words, ", ", &"`#{inspect(&1)}`")

  defp literal(value) when is_atom(value) or is_number(value) or is_binary(value), do: value
  defp literal(list) when is_list(list), do: Enum.map(list, &literal/1)
  defp literal({:{}, _, items}), do: items |> Enum.map(&literal/1) |> List.to_tuple()
  defp literal({left, right}), do: {literal(left), literal(right)}

  defp literal({:__aliases__, _, parts} = quoted) do
    if Enum.all?(parts, &is_atom/1), do: Module.concat(parts), else: code(quoted)
  end

  defp literal(other), do: code(other)

  @spec code(Macro.t()) :: no_return()
  defp code(quoted),
    do:
      wrong(quoted, "this is code. The file holds only values, because it is read and never run.")

  @spec wrong(Macro.t(), String.t()) :: no_return()
  defp wrong(quoted, message), do: throw({:sequent_settings, line(quoted), message})

  # The line of the first part that has one.
  defp line(quoted) do
    {_, line} =
      Macro.prewalk(quoted, nil, fn
        {_, meta, _} = part, nil when is_list(meta) -> {part, meta[:line]}
        part, line -> {part, line}
      end)

    line
  end

  # -- Answers -----------------------------------------------------------------------------------

  @doc "The reason for which an answer is accepted, or `nil`."
  @spec reason(t(), Answer.t()) :: String.t() | nil
  def reason(settings, answer) do
    if answer.verdict in @acceptable,
      do: Enum.find_value(settings.accept, &if(&1.claim == answer.claim, do: &1.reason))
  end

  @doc """
  The entries that are not needed any more. The claim is proved, or does not exist.

  `exists?` says whether the project has a module. Entries about other modules than the ones that were checked are left alone.
  """
  @spec stale(t(), [Answer.t()], [module()], (module() -> boolean())) :: [
          {entry(), :proved | :gone}
        ]
  def stale(settings, answers, checked, exists?) do
    verdicts = Enum.group_by(answers, & &1.claim, & &1.verdict)

    for %{claim: {_, {module, _, _}} = claim} = entry <- settings.accept,
        module in checked or not exists?.(module),
        problem = problem(Map.get(verdicts, claim, [])),
        do: {entry, problem}
  end

  defp problem([]), do: :gone
  defp problem(verdicts), do: if(Enum.all?(verdicts, &(&1 == :proved)), do: :proved)
end
