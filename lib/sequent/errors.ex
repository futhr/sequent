defmodule Sequent.Errors do
  @moduledoc """
  Identifies which exception a failing expression can raise.

  `@raises ArgumentError` says that a function may raise that one, and no other. So for each place that can be reached it has
  to be known what is raised there. It is known for `raise` with an exception that the code names, and for what the VM raises
  when no clause fits, a key is missing or a calculation fails. Everywhere else the answer is "not known", and such a place
  counts against the function.
  """

  alias Sequent.Models
  alias Sequent.State
  alias Sequent.Value

  @clauses %{
    case: CaseClauseError,
    cond: CondClauseError,
    with: WithClauseError,
    try: TryClauseError,
    fn: FunctionClauseError
  }

  @doc "The exception that is raised at a place, or `nil` if that is not known."
  @spec of(State.site()) :: module() | nil
  # A model says what a function of the library returns. What the function does when it fails can be written in another way there.
  def of(%{written_in: Models}), do: nil
  def of(%{reason: {:no_clause, {Models, _, _}}}), do: nil
  def of(%{reason: {:no_clause, {_, _, _}}}), do: FunctionClauseError
  def of(%{reason: {:no_clause, form}}), do: @clauses[form]
  def of(%{reason: :no_match}), do: MatchError
  def of(%{reason: {:absent, _}}), do: UndefinedFunctionError
  def of(%{reason: {:no_key, _}}), do: KeyError

  def of(%{reason: {:arithmetic, name}}) when name in [:+, :-, :*, :/, :div, :rem, :band, :bor],
    do: ArithmeticError

  def of(%{reason: {:raise, %Value{known: {:map, fields}}}}), do: exception(fields)
  def of(_), do: nil

  defp exception(%{__struct__: %Value{known: {:literal, module}}, __exception__: _}), do: module
  defp exception(_), do: nil

  @doc """
  Is something surely raised at this place? A call that is not understood may as well run forever, and one that breaks a
  `@requires` raises nothing.
  """
  @spec sure?(State.site()) :: boolean()
  def sure?(%{reason: reason}),
    do: not State.unknown_reason?(reason) and not State.broken_contract?(reason)

  @doc """
  Did a real call raise one of these exceptions?

      iex> Sequent.Errors.raised?({:raised, :error, "KeyError: key :a not found"}, [KeyError])
      true
      iex> Sequent.Errors.raised?({:raised, :throw, "KeyError: "}, [KeyError])
      false
  """
  @spec raised?(Sequent.Runner.outcome(), [module()]) :: boolean()
  def raised?({:raised, :error, %module{}}, modules), do: module in modules

  def raised?({:raised, :error, text}, modules) when is_binary(text),
    do: Enum.any?(modules, &String.starts_with?(text, inspect(&1) <> ": "))

  def raised?(_, _), do: false
end
