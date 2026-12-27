defmodule Sequent.Test.Expressions do
  @moduledoc """
  Random regular expressions, with texts that are hard for them.

  A text is hard if the expression matches nearly all of it, in as many ways as possible, and fails at the end. So each expression comes with
  a function that writes texts for it.
  """

  # What PCRE may need for each character, if an expression is bounded.
  @most 100
  @longest 400

  @pieces [
    {"a", "a"},
    {"b", "b"},
    {",", ","},
    {" ", " "},
    {".", "ab, 1"},
    {"[ab]", "ab"},
    {"[^,]", "ab 1"},
    {"[^ab]", ", 1"},
    {"\\w", "ab1"},
    {"\\d", "1"},
    {"\\s", " \n"},
    {"[ab,]", "ab,"},
    {"[^\\s,]", "ab1"}
  ]
  @again [
    {"", 1, 1},
    {"", 1, 1},
    {"", 1, 1},
    {"*", 0, 90},
    {"+", 1, 90},
    {"?", 0, 1},
    {"{1,3}", 1, 3},
    {"{2,}", 2, 90},
    {"*?", 0, 90},
    {"+?", 1, 90},
    {"{2}", 2, 2},
    {"{0,4}", 0, 4}
  ]

  @typedoc "Writes a text that the expression matches, more or less."
  @type writer :: (-> iodata())

  @doc "A random expression, and what writes texts for it."
  @spec random() :: {String.t(), writer()}
  def random do
    {source, writer} = expression(2)
    {Enum.random(["", "^", "^"]) <> source <> Enum.random(["", "$", "$", "!", "\\b"]), writer}
  end

  @doc "Some texts that are hard for this expression, and some that are hard for others."
  @spec texts(writer(), pos_integer()) :: [String.t()]
  def texts(writer, count) do
    for number <- 1..count do
      text = if rem(number, 3) == 0, do: repeated(), else: IO.iodata_to_binary(writer.())

      binary_part(text, 0, min(byte_size(text), @longest)) <>
        Enum.random(["", "!", "\n", " ", "a!", "\nb,", ",a\n"])
    end
  end

  @doc "Does PCRE need more than #{@most} steps for each character of this text?"
  @spec too_many?(String.t(), [term()], String.t()) :: boolean()
  def too_many?(source, options, text) do
    limits = [:report_errors, capture: :none, match_limit: @most * (byte_size(text) + 10)]
    {:ok, compiled} = :re.compile(source, options)
    :re.run(text, compiled, limits) == {:error, :match_limit}
  end

  defp expression(depth) do
    pieces = for _ <- 1..:rand.uniform(4), do: again(piece(depth))
    source = Enum.map_join(pieces, &elem(&1, 0))
    writer = fn -> Enum.map(pieces, fn {_, write} -> write.() end) end

    if :rand.uniform(8) == 1 do
      {other, write} = expression(max(depth - 1, 0))
      {source <> "|" <> other, fn -> Enum.random([writer, write]).() end}
    else
      {source, writer}
    end
  end

  defp again({source, write}) do
    {sign, least, most} = Enum.random(@again)
    # Either as often as possible, or as seldom.
    {source <> sign,
     fn -> List.duplicate(write.(), Enum.random([least, least + 1, most, most])) end}
  end

  defp piece(depth) do
    if depth > 0 and :rand.uniform(3) == 1 do
      {source, write} = expression(depth - 1)
      {Enum.random(["(", "(?:", "(?<n#{:rand.uniform(1_000_000)}>"]) <> source <> ")", write}
    else
      {source, letters} = Enum.random(@pieces)
      {source, fn -> letters |> String.graphemes() |> Enum.random() end}
    end
  end

  defp repeated do
    for _ <- 1..:rand.uniform(3), into: "" do
      part =
        Enum.map_join(1..:rand.uniform(4), fn _ ->
          Enum.random(["a", "b", ",", " ", "1", "\n", "-"])
        end)

      String.duplicate(part, Enum.random([1, 5, 60, 100]))
    end
  end
end
