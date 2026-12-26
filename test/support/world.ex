defmodule Sequent.Test.World do
  @moduledoc """
  An outside world for tests. It writes down what it is asked, and answers from a script.

  The script is a function from the arguments to `{:ok, value}` or `:raise`.
  """

  @spec ask(term()) :: term()
  def ask(question) do
    Process.put(__MODULE__, [question | Process.get(__MODULE__, [])])

    case answer(question) do
      {:ok, value} -> value
      :raise -> raise "the world says no to #{inspect(question)}"
    end
  end

  @doc "Gives another answer every time."
  @spec random(term()) :: term()
  def random(_), do: System.unique_integer()

  @spec answer(term()) :: {:ok, term()} | :raise
  def answer(:fail), do: :raise
  def answer({:give, value}), do: {:ok, value}
  def answer(question), do: {:ok, question}

  @doc "Runs a function and returns what it gave and what it asked, in order."
  @spec watch((-> term())) :: {{:ok, term()} | :raise, [term()]}
  def watch(fun) do
    Process.put(__MODULE__, [])

    result =
      try do
        {:ok, fun.()}
      rescue
        _ -> :raise
      catch
        _, _ -> :raise
      end

    {result, __MODULE__ |> Process.delete() |> Enum.reverse()}
  end
end
