defmodule Sequent.Specs do
  @moduledoc """
  Settles the assumption that a function keeps its `@spec`.

  An answer can lean on the `@spec` of a function in the project. Here that `@spec` is checked, also for private functions.
  The check can lean on further ones, and those can lean on the first. What counts in the end is the largest set of
  functions of which each keeps its `@spec` when the others do. All of them then keep it: a first result that breaks a
  `@spec` would have to come from calls that kept theirs.
  """

  alias Sequent.Answer
  alias Sequent.Program
  alias Sequent.Types.Form
  alias Sequent.Types.Generic

  @typedoc "A function, or one with a general `@spec` and the types at hand. See `Sequent.Types.Generic`."
  @type id :: Program.function_id() | Generic.id()

  @typedoc "What was found out: the largest set of functions that keep their `@spec`s, and those for which one failed."
  @type settled :: %{
          kept: MapSet.t(id()),
          refuted: MapSet.t(id()),
          models: %{id() => [Answer.assumption()]}
        }

  @doc "The functions whose `@spec` an answer leans on."
  @spec needed([Answer.t()]) :: [mfa()]
  def needed(answers) do
    for answer <- answers, {:spec, function} <- answer.assumptions, uniq: true, do: function
  end

  @doc """
  Finds out which of the `@spec`s hold that some answers lean on.

  `check` answers the claim `:keeps_spec` for a list of functions. `known` holds such answers that are there already, by
  function.
  """
  @spec settle(Program.t(), [id()], known, ([id()] -> {:ok, known} | error)) ::
          {:ok, settled()} | error
        when known: %{id() => Answer.t()}, error: {:error, term()}
  def settle(program, needed, known, check) do
    with {:ok, answers} <- collect(program, needed, known, check) do
      candidates =
        for {id, answer} <- answers,
            answer.verdict in [:proved, :proved_if, :proved_if_returns],
            into: %{},
            do: {id, dependencies(program, side(id), answer.assumptions)}

      refuted = for {id, %{verdict: :refuted}} <- answers, into: MapSet.new(), do: id
      kept = closed(candidates)

      {:ok,
       %{
         kept: kept |> Map.keys() |> MapSet.new(),
         refuted: refuted,
         models: models(kept, answers)
       }}
    end
  end

  # The models on which each `@spec` rests, also through those that it leans on.
  defp models(kept, answers) do
    own =
      Map.new(kept, fn {id, _} ->
        {id, for({:model, _, _} = model <- answers[id].assumptions, do: model)}
      end)

    for {id, _} <- kept,
        models = models([id], kept, own, %{}),
        models != [],
        into: %{},
        do: {id, models}
  end

  defp models([], _, own, seen),
    do: seen |> Map.keys() |> Enum.flat_map(&own[&1]) |> Enum.uniq() |> Enum.sort()

  defp models([id | rest], kept, own, seen) when is_map_key(seen, id),
    do: models(rest, kept, own, seen)

  defp models([id | rest], kept, own, seen),
    do: models(kept[id] ++ rest, kept, own, Map.put(seen, id, true))

  # Checks what is missing, then what those answers lean on, and so on.
  defp collect(program, needed, known, check) do
    missing? = &(not is_map_key(known, &1) and checkable?(program, &1))

    case needed |> Enum.filter(missing?) |> Enum.uniq() do
      [] ->
        {:ok, known}

      missing ->
        with {:ok, answers} <- check.(Enum.sort(missing)) do
          next =
            for {id, answer} <- answers,
                needed when needed != :other <-
                  dependencies(program, side(id), answer.assumptions),
                do: needed

          collect(program, next, Map.merge(known, answers), check)
        end
    end
  end

  defp checkable?(program, id) do
    {_, module, _, _} = function = Generic.function(id)
    Program.own?(program, module) and Program.defined?(program, function)
  end

  defp side(id), do: id |> Generic.function() |> elem(0)

  @doc "The assumption that this `@spec` is kept."
  @spec assumption(id()) :: Answer.assumption()
  def assumption({{_, module, name, arity}, instance}),
    do: {:spec_for, {module, name, arity}, instance}

  def assumption({_, module, name, arity}), do: {:spec, {module, name, arity}}

  @doc "The function as code of the given side sees it."
  @spec on_side(Program.t(), Program.side(), mfa()) :: Program.function_id()
  def on_side(program, side, {module, name, arity}),
    do: {Program.side_of(program, side, module), module, name, arity}

  # Whether a call returns does not matter here: the `@spec` says what is true when it does. Models are not checked here. What
  # rests on one is kept with it, see `models/2`.
  defp dependencies(program, side, assumptions) do
    for assumption <- assumptions,
        elem(assumption, 0) not in [:returns, :model] do
      case assumption do
        {:spec, function} -> on_side(program, side, function)
        {:spec_for, function, instance} -> {on_side(program, side, function), instance}
        _ -> :other
      end
    end
  end

  defp closed(candidates) do
    supported =
      Map.filter(candidates, fn {_, needs} -> Enum.all?(needs, &is_map_key(candidates, &1)) end)

    if map_size(supported) == map_size(candidates), do: candidates, else: closed(supported)
  end

  @doc """
  Drops the assumptions that were settled. An answer without assumptions is `:proved`. `models` has those on which a settled one
  rests, and these take its place.
  """
  @spec drop(Answer.t(), (Answer.assumption() -> boolean()), %{
          Answer.assumption() => [Answer.assumption()]
        }) :: Answer.t()
  def drop(answer, settled?, models \\ %{}) do
    {settled, open} = Enum.split_with(answer.assumptions, settled?)
    assumptions = Enum.uniq(open ++ Enum.flat_map(settled, &Map.get(models, &1, [])))

    verdict =
      if answer.verdict == :proved_if and assumptions == [], do: :proved, else: answer.verdict

    leans_on = Enum.uniq(answer.leans_on ++ settled)
    %{answer | assumptions: assumptions, verdict: verdict, leans_on: leans_on}
  end

  @doc """
  An answer that leans on something wrong is no answer. What is wrong is then named in `detail`.
  """
  @spec without_refuted(Answer.t(), (Answer.assumption() -> boolean())) :: Answer.t()
  def without_refuted(answer, refuted?) do
    case Enum.filter(answer.assumptions, refuted?) do
      [] ->
        answer

      refuted ->
        %{
          answer
          | verdict: :unknown,
            kind: :refuted_assumption,
            detail: refuted,
            assumptions: [],
            leans_on: [],
            sites: []
        }
    end
  end

  @doc "Does the function have one `@spec` in each of the two versions?"
  @spec in_both?(Program.t(), mfa()) :: boolean()
  def in_both?(program, {module, name, arity}),
    do:
      Enum.all?(
        [:new, :old],
        &match?([_], Program.signatures(program, {&1, module, name, arity}))
      )

  @doc "The declared types of the arguments of a function with one `@spec`."
  @spec arguments(Program.t(), Program.function_id()) :: [Form.typed()]
  def arguments(program, {side, module, _, _} = function) do
    [{types, _, bounds}] = Program.signatures(program, function)
    Enum.map(types, &{&1, Form.scope(side, module, bounds)})
  end
end
