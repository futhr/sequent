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

  @typedoc "What was found out about functions: a set that keeps its `@spec`s."
  @type kept :: MapSet.t(Program.function_id())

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
  @spec settle(Program.t(), [Program.function_id()], known, ([Program.function_id()] ->
                                                               {:ok, known} | error)) ::
          {:ok, kept()} | error
        when known: %{Program.function_id() => Answer.t()}, error: {:error, term()}
  def settle(program, needed, known, check) do
    with {:ok, answers} <- collect(program, needed, known, check) do
      candidates =
        for {{side, _, _, _} = function, answer} <- answers,
            answer.verdict in [:proved, :proved_if, :proved_if_returns],
            into: %{},
            do: {function, dependencies(program, side, answer.assumptions)}

      {:ok, candidates |> closed() |> Map.keys() |> MapSet.new()}
    end
  end

  # Checks what is missing, then what those answers lean on, and so on.
  defp collect(program, needed, known, check) do
    missing? = &(not is_map_key(known, &1) and checkable?(program, &1))

    case needed |> Enum.filter(missing?) |> Enum.uniq() do
      [] ->
        {:ok, known}

      missing ->
        with {:ok, answers} <- check.(Enum.sort(missing)) do
          next =
            for {{side, _, _, _}, answer} <- answers, {:spec, function} <- answer.assumptions do
              on_side(program, side, function)
            end

          collect(program, next, Map.merge(known, answers), check)
        end
    end
  end

  defp checkable?(program, {_, module, _, _} = function),
    do: Program.own?(program, module) and Program.defined?(program, function)

  @doc "The function as code of the given side sees it."
  @spec on_side(Program.t(), Program.side(), mfa()) :: Program.function_id()
  def on_side(program, side, {module, name, arity}),
    do: {Program.side_of(program, side, module), module, name, arity}

  # Whether a call returns does not matter here: the `@spec` says what is true when it does.
  defp dependencies(program, side, assumptions) do
    for assumption <- assumptions, not match?({:returns, _, _}, assumption) do
      case assumption do
        {:spec, function} -> on_side(program, side, function)
        _ -> :other
      end
    end
  end

  defp closed(candidates) do
    supported =
      Map.filter(candidates, fn {_, needs} -> Enum.all?(needs, &is_map_key(candidates, &1)) end)

    if map_size(supported) == map_size(candidates), do: candidates, else: closed(supported)
  end

  @doc "Drops the assumptions that were settled. An answer without assumptions is `:proved`."
  @spec drop(Answer.t(), (Answer.assumption() -> boolean())) :: Answer.t()
  def drop(answer, settled?) do
    assumptions = Enum.reject(answer.assumptions, settled?)

    verdict =
      if answer.verdict == :proved_if and assumptions == [], do: :proved, else: answer.verdict

    %{answer | assumptions: assumptions, verdict: verdict}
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
