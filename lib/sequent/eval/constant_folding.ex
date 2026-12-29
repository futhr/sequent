defmodule Sequent.Eval.ConstantFolding do
  @moduledoc """
  Evaluates pure library calls whose arguments are known.

  The module list limits which implementations can run. `Sequent.Library` checks
  the individual function and `Sequent.Runner` limits the work. Compiler rewrites
  can change the result of some arithmetic expressions, so those stay symbolic.

  Only an exported function can be run by its name. While library code is read,
  its private functions get known arguments as well, and those calls are read
  from their clauses. See SQ03-R54.
  """

  alias Sequent.Eval
  alias Sequent.Library
  alias Sequent.Primitives.Neutral
  alias Sequent.Program
  alias Sequent.Runner
  alias Sequent.Size
  alias Sequent.State
  alias Sequent.Value

  @computed [
    Atom,
    Base,
    Bitwise,
    Enum,
    Float,
    Integer,
    Keyword,
    List,
    Map,
    String,
    Tuple,
    :base64,
    :binary,
    :erlang,
    :lists,
    :maps,
    :math,
    :string,
    :unicode
  ]
  # Larger integers and results are not computed while reading.
  @largest_integer Bitwise.bsl(1, 512)
  @largest_result 4_000

  @doc """
  Returns the result and updated state, recording a VM error as a failure site.
  Returns `:no` when the caller should continue with symbolic evaluation.
  """
  @spec call(State.t(), Program.function_id(), [Value.t()]) :: Eval.result() | :no
  def call(state, {_, module, name, arity} = function, arguments) do
    with true <- module in @computed or {module, name, arity} == {String.Chars, :to_string, 1},
         {:ok, terms} <- Value.literals(arguments),
         :pure <- Library.purity({module, name, arity}),
         true <- Enum.all?(terms, &small?/1) and simple?(module, terms),
         false <- Neutral.depends?({module, name, arity}, terms),
         false <- Program.absent?(state.program, function) do
      case Runner.run(fn -> apply(module, name, terms) end,
             reductions: 100_000,
             heap_words: 500_000
           ) do
        {:returned, result} ->
          known_result(state, result)

        {:raised, :error, _} ->
          {State.nothing(), State.raise_if(state, true, {:raises, {module, name, arity}})}

        {:raised, _, _} ->
          :no

        :limit ->
          :no
      end
    else
      _ -> :no
    end
  end

  # Turning a list or a tuple into text can be done by code of the project.
  defp simple?(String.Chars, [term]),
    do: is_atom(term) or is_number(term) or is_binary(term) or term == []

  defp simple?(_, _), do: true

  defp small?(term) when is_integer(term), do: abs(term) < @largest_integer
  defp small?([head | tail]), do: small?(head) and small?(tail)
  defp small?(term) when is_tuple(term), do: term |> Tuple.to_list() |> small?()
  defp small?(term) when is_map(term), do: term |> Map.to_list() |> small?()
  defp small?(_), do: true

  defp known_result(state, result) do
    if Size.within?(result, @largest_result) and plain?(result),
      do: State.literal(state, result),
      else: :no
  end

  defp plain?([head | tail]), do: plain?(head) and plain?(tail)
  defp plain?(term) when is_tuple(term), do: term |> Tuple.to_list() |> plain?()
  defp plain?(term) when is_map(term), do: term |> Map.to_list() |> plain?()
  defp plain?(term), do: is_number(term) or is_atom(term) or is_binary(term) or term == []
end
