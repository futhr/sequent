defmodule Sequent.Settings do
  @moduledoc """
  Reads accepted claims, allowed verdicts and model mappings from `.sequent.exs`.

      [
        allow: [:proved_if],
        accept: [
          {Knapsack, :pick, 2, :ensures, "needs a fact about sorted input, see issue 12"}
        ],
        models: [
          {&Geo.distance/2, &GeoModel.distance/2}
        ]
      ]

  `allow:` takes the same words as `--allow` of `mix sequent`, and holds for every answer. `accept:` is about one claim each. An
  entry has the module, the name, the arity, the claim, and a reason. The claim is one of `:law`, `:ensures`, `:never_raises`
  and `:keeps_spec`.

  A claim that is refuted cannot be accepted. An entry that is not needed any more is reported, so the list does not grow old.

  `models:` names functions that a proof reads in place of others, see `Sequent.Modelled`.

  `extensions: [GeometryPack]` reads model bindings from `Sequent.Extension`
  manifests. No two bindings may replace the same function.

  The file is data. It is read, and never run.
  """

  # The names in this file are those of the project.
  # credo:disable-for-this-file Credo.Check.Warning.UnsafeToAtom

  alias Sequent.Answer
  alias Sequent.Extension
  alias Sequent.Modelled

  @file_name ".sequent.exs"
  @claims [:law, :ensures, :never_raises, :keeps_spec]
  @allowable [:proved_if, :proved_if_returns, :unknown, :open, :same_if]
  @acceptable [:proved_if, :proved_if_returns, :unknown]

  defstruct allow: [], accept: [], models: [], extensions: []

  @typedoc "A claim that is accepted without a proof, why, and the line that says so."
  @type entry :: %{claim: Answer.claim(), reason: String.t(), line: pos_integer()}

  @type t :: %__MODULE__{
          allow: [String.t()],
          accept: [entry()],
          extensions: [{module(), pos_integer()}],
          models: [Modelled.entry()]
        }

  @doc "The name of the file."
  @spec file_name() :: String.t()
  def file_name, do: @file_name

  @doc "Reads the file in a folder. Without a file nothing is allowed or accepted."
  @spec read(Path.t()) :: {:ok, t()} | {:error, String.t()}
  def read(folder) do
    case folder |> Path.join(@file_name) |> File.read() do
      {:ok, text} -> with {:ok, settings} <- parse(text), do: resolve(settings)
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

      wrong(
        quoted,
        "the file holds a list with `allow:`, `accept:`, `models:` and `extensions:`."
      )
    end

    for {key, value} <- quoted, reduce: %__MODULE__{} do
      settings ->
        case key do
          :allow ->
            %{settings | allow: settings.allow ++ allowed(value)}

          :accept ->
            %{settings | accept: settings.accept ++ accepted(value)}

          :extensions ->
            extend(settings, value)

          :models ->
            %{settings | models: settings.models ++ modelled(value)}

          other ->
            wrong(
              value,
              "there is no setting `#{other}:`. There are `allow:`, `accept:`, `models:` and `extensions:`."
            )
        end
    end
  end

  defp extend(settings, value) do
    modules = literal(value)

    unless is_list(modules) and Enum.all?(modules, &module_name?/1),
      do: wrong(value, "`extensions:` expects a list of Elixir modules.")

    additions = Enum.zip_with(modules, value, fn mod, quoted -> {mod, line(quoted) || 1} end)
    all = settings.extensions ++ additions
    if all != Enum.uniq_by(all, &elem(&1, 0)), do: wrong(value, "An extension was listed twice.")
    %{settings | extensions: all}
  end

  defp module_name?(module) when is_atom(module),
    do: String.starts_with?(Atom.to_string(module), "Elixir.")

  defp module_name?(_), do: false

  defp resolve(settings) do
    with {:ok, bindings} <- models_from(settings.extensions) do
      entries = settings.models ++ bindings

      if length(entries) == map_size(Modelled.by_function(entries)),
        do: {:ok, %{settings | models: entries}},
        else: {:error, "#{@file_name}: two models replace the same function."}
    end
  end

  defp models_from(modules) do
    Enum.reduce_while(modules, {:ok, []}, fn {mod, line}, {:ok, entries} ->
      case Extension.read(mod) do
        {:ok, manifest} ->
          extra = for {f, m} <- manifest.models, do: %{function: f, model: m, line: line}
          {:cont, {:ok, entries ++ extra}}

        {:error, reason} ->
          {:halt, {:error, "#{place(line)}: #{reason}"}}
      end
    end)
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

  defp modelled(pairs) when is_list(pairs) do
    entries = Enum.map(pairs, &model/1)

    for {pair, at} <- Enum.with_index(pairs),
        %{function: function} = Enum.at(entries, at),
        Enum.any?(Enum.take(entries, at), &(&1.function == function)),
        do: wrong(pair, "there are two models for this function.")

    entries
  end

  defp modelled(other), do: no_model(other)

  defp model({function, model} = pair) do
    with {_, _, arity} = function <- capture(function),
         {_, _, ^arity} = model <- capture(model) do
      %{function: function, model: model, line: line(pair) || 1}
    else
      _ -> no_model(pair)
    end
  end

  defp model(other), do: no_model(other)

  # `&Geo.distance/2` is a name here, and nothing is called.
  defp capture({:&, _, [{:/, _, [{{:., _, [module, name]}, _, []}, arity]}]})
       when is_atom(name) and is_integer(arity),
       do: {literal(module), name, arity}

  defp capture(_), do: nil

  @spec no_model(Macro.t()) :: no_return()
  defp no_model(quoted) do
    wrong(
      quoted,
      "an entry of `models:` is `{&Module.name/arity, &Model.name/arity}`, with the same arity twice."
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
