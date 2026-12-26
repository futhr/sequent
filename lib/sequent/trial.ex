defmodule Sequent.Trial do
  @moduledoc """
  Runs a function on random arguments that fit its `@spec`, and looks for a call that goes wrong.

  Only pure functions are run. The arguments depend on nothing but the function and its code, so a failure
  that was found once is found again.
  """

  alias Sequent.Generate
  alias Sequent.Program
  alias Sequent.Purity
  alias Sequent.Reader
  alias Sequent.Runner
  alias Sequent.Types.Form

  @enforce_keys [:types, :result, :call, :outcomes]
  defstruct [:types, :result, :call, :outcomes]

  @type t :: %__MODULE__{
          types: [Form.typed()],
          result: Form.typed(),
          call: ([term()] -> Runner.outcome()),
          outcomes: [{[term()], Runner.outcome()}]
        }

  @doc """
  Runs a function `count` times. Gives `nil` when it cannot be run: it has effects, or its `@spec` has a part for which
  no values can be made.
  """
  @spec run(Program.t(), Program.function_id(), Reader.signature(), non_neg_integer()) ::
          t() | nil
  def run(program, {side, module, name, arity} = function, {types, result, bounds}, count) do
    scope = Form.scope(side, module, bounds)
    types = Enum.map(types, &{&1, scope})
    literals = Generate.literals(program, function)
    options = [seed: {module, name, arity}, count: count, literals: literals]

    with true <- Purity.pure?(program, function),
         {:ok, inputs} <- Generate.values(program, types, options) do
      call = fn arguments -> Runner.run(fn -> apply(module, name, arguments) end) end
      outcomes = Enum.map(inputs, &{&1, call.(&1)})
      %__MODULE__{types: types, result: {result, scope}, call: call, outcomes: outcomes}
    else
      _ -> nil
    end
  end

  @doc "A call for which `wrong?` holds, made as small as possible, or `nil`."
  @spec example(Program.t(), t(), (Runner.outcome() -> boolean())) ::
          Sequent.Answer.example() | nil
  def example(program, trial, wrong?) do
    with {arguments, _} <- Enum.find(trial.outcomes, fn {_, outcome} -> wrong?.(outcome) end) do
      smaller = Generate.shrink(program, trial.types, arguments, &wrong?.(trial.call.(&1)))
      %{arguments: smaller, outcome: trial.call.(smaller)}
    end
  end

  @doc "How many calls were made, and how many of them returned."
  @spec counts(t()) :: %{tried: non_neg_integer(), returned: non_neg_integer()}
  def counts(trial) do
    returned = Enum.count(trial.outcomes, &match?({_, {:returned, _}}, &1))
    %{tried: length(trial.outcomes), returned: returned}
  end
end
