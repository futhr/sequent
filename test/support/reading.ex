defmodule Sequent.Test.Reading do
  @moduledoc """
  Compares how the functions of the standard library are read with what they do.

  Each function that has no effects is called with random arguments that fit its `@spec`. Sequent reads the same call twice: by what it
  knows about the function, and by its code. It gets the arguments as unknown values. Then the real result is put in place of the
  unknown one. Nothing that was read may contradict it: not the result, not whether the call returns, and none of the facts.

  A third time, its code is read with the arguments as they are. Then calls inside of the library get known values too, also those of
  private functions.
  """

  alias Sequent.Answer
  alias Sequent.Eval.Call
  alias Sequent.Generate
  alias Sequent.Library
  alias Sequent.Program
  alias Sequent.Purity
  alias Sequent.Runner
  alias Sequent.State
  alias Sequent.Test.Concrete
  alias Sequent.Types.Form
  alias Sequent.Types.Member
  alias Sequent.Value

  @typedoc """
  `:exact` if everything was known, and `:open` if a part was not. `noticed?` says whether something else in place of the real
  result would have been a contradiction. It is `nil` for a call that raised.
  """
  @type one :: %{
          how: :model | :code | :known,
          verdict: :exact | :open | {:wrong, [term()]},
          arguments: [term()],
          noticed?: boolean() | nil
        }

  @doc "The functions of the library that can be compared."
  @spec functions(Program.t(), [module()]) :: [Program.function_id()]
  def functions(program, modules \\ Enum.map(Library.elixir_modules(), &elem(&1, 0))) do
    for module <- modules,
        {name, arity} <- Program.exports(program, :new, module),
        Library.purity({module, name, arity}) in [:pure, :new],
        Program.signatures(program, {:new, module, name, arity}) != [],
        do: {:new, module, name, arity}
  end

  @doc "Compares `count` calls of a function. The same seed gives the same calls."
  @spec compare(Program.t(), Program.function_id(), pos_integer(), term()) :: [one()]
  def compare(program, {_, module, name, _} = function, count, seed) do
    [signature | _] = Program.signatures(program, function)

    case Generate.arguments(program, {:new, module}, signature,
           count: count,
           seed: {seed, module, name}
         ) do
      {:ok, inputs} ->
        for {arguments, real} <- Enum.zip(inputs, Runner.each(inputs, &quietly(module, name, &1))),
            real != :limit,
            how <- [:model, :code, :known],
            do: one(program, function, arguments, real(real), how)

      _ ->
        []
    end
  end

  @doc """
  Can the code of this function be read to its end, whatever the arguments are? If not, this says why: there is no code, or it is too long
  for the steps that one question has.
  """
  @spec readable(Program.t(), Program.function_id()) :: :ok | :no_code | :too_long
  def readable(program, {_, _, _, arity} = function) do
    if Program.clauses(program, function) do
      {values, state} =
        Enum.map_reduce(1..arity//1, State.new(program), fn _, state ->
          {symbol, state} = State.fresh(state, :V)
          {Value.new(symbol), state}
        end)

      Call.read(state, function, values)
      :ok
    else
      :no_code
    end
  catch
    {:sequent, :out_of_fuel} -> :too_long
  end

  @doc """
  Runs what a sweep has proved once more, with `count` other arguments. Gives the calls that contradict an answer.

  Only answers without a condition are looked at, about functions that touch nothing.
  """
  @spec contradicted(Program.t(), [Answer.t()], pos_integer(), term()) :: [
          {Answer.claim(), [term()], term()}
        ]
  def contradicted(program, answers, count, seed) do
    for %{verdict: :proved, assumptions: [], claim: {kind, {module, name, arity} = mfa}} = answer <-
          answers,
        function = {:new, module, name, arity},
        Purity.touches_nothing?(program, function) and exported?(mfa),
        [{types, result, bounds} = signature] <- [Program.signatures(program, function)],
        {:ok, inputs} <- [
          Generate.arguments(program, {:new, module}, signature,
            count: count,
            seed: {seed, types, name}
          )
        ],
        {arguments, outcome} <- Enum.zip(inputs, Runner.each(inputs, &quietly(module, name, &1))),
        contradicts?(
          kind,
          outcome,
          &Member.of?(program, &1, {result, Form.scope(:new, module, bounds)})
        ),
        do: {answer.claim, arguments, outcome}
  end

  defp exported?({module, name, arity}),
    do: Code.ensure_loaded?(module) and function_exported?(module, name, arity)

  defp contradicts?(:never_raises, {:raised, _, _}, _), do: true
  defp contradicts?(:keeps_spec, {:returned, value}, fits?), do: fits?.(value) == false
  defp contradicts?(_, _, _), do: false

  # Some functions warn about deprecated arguments.
  defp quietly(module, name, arguments) do
    {result, _} = Code.with_diagnostics(fn -> apply(module, name, arguments) end)
    result
  end

  defp real({:returned, value}), do: {:ok, value}
  defp real({:raised, _, _}), do: :raise

  defp one(program, function, arguments, real, how) do
    given = if how == :known, do: &State.literal(&2, &1), else: &Concrete.hidden(&2, &1)
    {values, state} = Enum.map_reduce(arguments, State.new(program, repeatable: true), given)

    {result, state} =
      if how == :model,
        do: Call.remote(state, function, values),
        else: Call.read(state, function, values)

    verdict =
      case Concrete.wrong(state, result, real) do
        [] -> if match?({:known, _, _}, Concrete.run(state, result)), do: :exact, else: :open
        problems -> {:wrong, problems}
      end

    noticed? =
      with {:ok, value} <- real, do: Concrete.wrong(state, result, {:ok, {:other, value}}) != []

    %{
      how: how,
      verdict: verdict,
      arguments: arguments,
      noticed?: if(noticed? != :raise, do: noticed?)
    }
  catch
    # A function that is too long to read is an unknown part.
    {:sequent, :out_of_fuel} -> %{how: how, verdict: :open, arguments: arguments, noticed?: false}
  end
end
