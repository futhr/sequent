defmodule Sequent.Engine.Reply do
  @moduledoc """
  Reads the values that the engine prints.

  A number is an integer, a name is a string, and everything in parentheses is a list. Names never become atoms, because
  the text comes from outside.
  """

  @type value :: integer() | String.t() | [value()]

  @doc """
  Reads a reply to `(get-value (...))`, in the order in which the values were asked for.

      iex> Sequent.Engine.Reply.values("((x0 (I (- 5))) (x1 N))", 2)
      {:ok, [["I", -5], "N"]}
      iex> Sequent.Engine.Reply.values("(error \\"cannot get value\\")", 2)
      :error
      iex> Sequent.Engine.Reply.values("((x0 (I 5)", 1)
      :error
  """
  @spec values(String.t(), non_neg_integer()) :: {:ok, [value()]} | :error
  def values(text, count) do
    with {:ok, pairs} <- read(text),
         true <-
           is_list(pairs) and length(pairs) == count and Enum.all?(pairs, &match?([_, _], &1)) do
      {:ok, Enum.map(pairs, &List.last/1)}
    else
      _ -> :error
    end
  end

  @doc """
  Writes a value as the engine reads it.

      iex> ["store", "a", ["I", -5]] |> Sequent.Engine.Reply.print() |> IO.iodata_to_binary()
      "(store a (I (- 5)))"
  """
  @spec print(value()) :: iodata()
  def print(number) when is_integer(number) and number < 0,
    do: ["(- ", Integer.to_string(-number), ")"]

  def print(number) when is_integer(number), do: Integer.to_string(number)
  def print(name) when is_binary(name), do: name
  def print(values), do: ["(", values |> Enum.map(&print/1) |> Enum.intersperse(" "), ")"]

  defp read(text) do
    tokens = Regex.scan(~r/[()]|"[^"]*"|[^\s()"]+/, text) |> Enum.map(&hd/1)

    case parse(tokens, []) do
      {:ok, [value]} -> {:ok, value}
      _ -> :error
    end
  end

  # `open` has the lists that have begun, innermost first, each with its values so far in reverse.
  defp parse(tokens, open, done \\ [])
  defp parse([], [], done), do: {:ok, Enum.reverse(done)}
  defp parse([], _, _), do: :error
  defp parse(["(" | rest], open, done), do: parse(rest, [done | open], [])
  defp parse([")" | _], [], _), do: :error

  defp parse([")" | rest], [outer | open], done),
    do: parse(rest, open, [done |> Enum.reverse() |> negative() | outer])

  defp parse([word | rest], open, done) do
    value =
      case Integer.parse(word) do
        {number, ""} -> number
        _ -> word
      end

    parse(rest, open, [value | done])
  end

  defp negative(["-", number]) when is_integer(number), do: -number
  defp negative(values), do: values
end
