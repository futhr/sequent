defmodule Sequent.Primitives.Steps do
  @moduledoc """
  Recognises regular expressions whose step count grows at most linearly with input size.

  PCRE gives up after ten million steps. Since Elixir 1.20.5, `Regex.match?/2` and the others raise then, and before they said that nothing
  matches. For `^(a+)+$` a text of 30 characters is enough, and for an expression that looks harmless, such as `^\\s*(.*?)\\s*$`, a
  thousand spaces. So it must not be said of them that they return.

  An expression is **bounded** when the next character decides at each repetition and at each choice which way to go. Then there is one way
  through a text, and going back costs one step for each character. It does not matter either if everything behind such a place may be
  empty, because then nothing fails and PCRE never goes back. One repetition may be open, as in `(.*): (.*)`, if there is no other
  one behind it after which something can fail. Whatever is not understood here is not bounded.

  What is bounded needs a text of about 100,000 characters or more to reach the limit. That is a limit of the VM like others, see SQ.01.
  """
  import Bitwise

  # The most steps that are allowed: some for any text, and some for each character. Both leave room, because PCRE counts in its own way.
  @most_fixed 400
  @most_each 40
  @bytes for byte <- 0..255, into: <<>>, do: <<byte>>
  @anchors ["^", "$", "\\b", "\\B", "\\A", "\\z", "\\Z", "\\G"]

  @typep set :: non_neg_integer()
  @typep repeated :: {non_neg_integer(), pos_integer() | :infinity}
  @typep item :: :anchor | {:one, set(), repeated()} | {:group, [[item()]], repeated()}

  # What is known about the part of the expression that comes after a place: the characters that it can begin with, how many steps it takes at most
  # to go through it and back in every way, and whether nothing in it can fail. If it has a repetition without an end, there are steps for
  # each character.
  @typep behind :: %{
           first: set(),
           fixed: pos_integer(),
           each: non_neg_integer(),
           sure?: boolean()
         }

  @doc """
  Does the number of steps of this expression grow no faster than the text?

      iex> for source <- [",", "^\\\\w+$", "^\\\\d+(,\\\\d+)*$", "(.*): (.*)", "^\\\\d+-\\\\d+$"], do: Sequent.Primitives.Steps.bounded?(source, [])
      [true, true, true, true, true]
      iex> for source <- ["^(a+)+$", "^\\\\s*(.*?)\\\\s*$", "(a|ab)*c", "(\\\\w) \\\\1"], do: Sequent.Primitives.Steps.bounded?(source, [])
      [false, false, false, false]
  """
  @spec bounded?(String.t(), [term()]) :: boolean()
  def bounded?(source, options) do
    with false <- Enum.any?([:extended, :unicode, :ucp], &(&1 in options)),
         {branches, ""} <- branches(source, options) do
      branches |> choice(%{first: 0, fixed: 1, each: 0, sure?: true}, false) |> priced()
      true
    else
      _ -> false
    end
  catch
    :not_bounded -> false
  end

  # -- Reading an expression ---------------------------------------------------------------------

  @spec branches(String.t(), [term()]) :: {[[item()]], String.t()}
  defp branches(text, options), do: branches(text, options, [], [])

  defp branches("|" <> rest, options, items, done),
    do: branches(rest, options, [], [Enum.reverse(items) | done])

  defp branches(text, _, items, done) when text == "" or binary_part(text, 0, 1) == ")",
    do: {[Enum.reverse(items) | done], text}

  defp branches(text, options, items, done) do
    {item, rest} = item(text, options)
    branches(rest, options, [item | items], done)
  end

  defp item("(" <> rest, options) do
    {branches, rest} = rest |> inside() |> branches(options)

    case rest do
      ")" <> rest ->
        {repeated, rest} = repeated(rest)
        {{:group, branches, repeated}, rest}

      "" ->
        throw(:not_bounded)
    end
  end

  defp item(text, options) do
    piece = piece(text)
    rest = binary_part(text, byte_size(piece), byte_size(text) - byte_size(piece))

    if piece in @anchors do
      if repeated(rest) != {{1, 1}, rest}, do: throw(:not_bounded)
      {:anchor, rest}
    else
      {repeated, rest} = repeated(rest)
      {{:one, set(piece, options), repeated}, rest}
    end
  end

  defp inside("?:" <> rest), do: rest

  defp inside("?" <> _ = text) do
    case Regex.run(~r/\A\?P?<[A-Za-z_][A-Za-z_0-9]*>/, text, return: :index) do
      [{0, size}] -> binary_part(text, size, byte_size(text) - size)
      nil -> throw(:not_bounded)
    end
  end

  defp inside("*" <> _), do: throw(:not_bounded)
  defp inside(text), do: text

  # One character of the expression, one that is escaped, or a set of them.
  defp piece("[^]" <> rest), do: "[^]" <> class(rest)
  defp piece("[^" <> rest), do: "[^" <> class(rest)
  defp piece("[]" <> rest), do: "[]" <> class(rest)
  defp piece("[" <> rest), do: "[" <> class(rest)

  defp piece(<<"\\", letter, _::binary>>) when letter in ~c"dDwWsShHvVntrfaebBAzZG",
    do: <<"\\", letter>>

  defp piece(<<"\\", other, _::binary>>)
       when other in 32..126 and other not in ?a..?z and other not in ?A..?Z and
              other not in ?0..?9,
       do: <<"\\", other>>

  defp piece(<<other, _::binary>>) when other in ~c"\\{*+?", do: throw(:not_bounded)
  defp piece(<<other, _::binary>>), do: <<other>>

  defp class("]" <> _), do: "]"

  defp class("[:" <> rest) do
    case :binary.split(rest, ":]") do
      [name, rest] -> "[:" <> name <> ":]" <> class(rest)
      _ -> throw(:not_bounded)
    end
  end

  defp class(<<"\\", other, rest::binary>>) when other not in ~c"QENXRC",
    do: <<"\\", other>> <> class(rest)

  defp class(<<other, rest::binary>>) when other != ?\\, do: <<other>> <> class(rest)
  defp class(_), do: throw(:not_bounded)

  @spec repeated(String.t()) :: {repeated(), String.t()}
  defp repeated(text) do
    case Regex.run(~r/\A(?:([*+?])|\{([0-9]{1,5})(,?)([0-9]{0,5})\})[?+]?/, text) do
      nil ->
        {{1, 1}, text}

      [all | parts] ->
        {parts |> times() |> sensible(),
         text |> binary_part(byte_size(all), byte_size(text) - byte_size(all)) |> once()}
    end
  end

  defp times(["*"]), do: {0, :infinity}
  defp times(["+"]), do: {1, :infinity}
  defp times(["?"]), do: {0, 1}
  defp times(["", least, "", ""]), do: {String.to_integer(least), String.to_integer(least)}
  defp times(["", least, ",", ""]), do: {String.to_integer(least), :infinity}
  defp times(["", least, ",", most]), do: {String.to_integer(least), String.to_integer(most)}
  defp times(_), do: throw(:not_bounded)

  defp sensible({_, 0}), do: throw(:not_bounded)
  defp sensible(repeated), do: repeated

  # A repetition of a repetition.
  defp once(<<sign, _::binary>>) when sign in ~c"*+?{", do: throw(:not_bounded)
  defp once(text), do: text

  # PCRE is asked for the bytes that a piece matches, so that all options count.
  defp set(piece, options) do
    options =
      Enum.filter(options, &(&1 in [:caseless, :dotall, :multiline] or match?({:newline, _}, &1)))

    case :re.run(@bytes, piece, [:global, {:capture, :first, :index} | options]) do
      {:match, found} -> for [{byte, 1}] <- found, reduce: 0, do: (set -> set ||| 1 <<< byte)
      :nomatch -> 0
    end
  rescue
    ArgumentError -> throw(:not_bounded)
  end

  # -- Counting the steps ------------------------------------------------------------------------

  # From the end to the beginning, because what comes next decides. `again?` is true inside of a repetition: there each choice has to
  # be clear, since two ways that are taken again and again are far too many.
  @spec sequence([item()], behind(), boolean()) :: behind()
  defp sequence(items, behind, again?),
    do: List.foldr(items, behind, &(&1 |> item(&2, again?) |> priced()))

  # Whoever gets to a place behind which nothing can fail is done. So what is there runs once, however many ways lead to it.
  defp priced(%{fixed: fixed, each: each}) when fixed > @most_fixed or each > @most_each,
    do: throw(:not_bounded)

  defp priced(%{sure?: true} = behind), do: %{behind | fixed: 1, each: 0}
  defp priced(behind), do: behind

  defp item(:anchor, behind, _), do: %{behind | fixed: behind.fixed + 1, sure?: false}

  defp item({:one, set, {1, 1}}, behind, _),
    do: %{behind | first: set, fixed: behind.fixed + 1, sure?: false}

  defp item({:one, set, repeated}, behind, again?),
    do: repeat(set, repeated, {1, 0}, behind, again?)

  defp item({:group, branches, {1, 1}}, behind, again?), do: choice(branches, behind, again?)

  defp item({:group, branches, {0, 1}}, behind, again?),
    do: choice([[] | branches], behind, again?)

  defp item({:group, branches, repeated}, behind, again?) do
    first = first(branches)

    inside =
      choice(branches, %{first: first ||| behind.first, fixed: 1, each: 0, sure?: false}, true)

    repeat(first, repeated, {inside.fixed, inside.each}, behind, again?)
  end

  # Something that begins with one of these characters, again and again. `price` is what it costs once, and for each character in it.
  defp repeat(set, {least, most} = repeated, price, behind, again?) do
    clear? = behind.sure? or least == most or (set &&& behind.first) == 0
    if not clear? and again?, do: throw(:not_bounded)
    {fixed, each} = steps(repeated, price, behind, clear?)

    %{
      first: if(least == 0, do: set ||| behind.first, else: set),
      fixed: fixed,
      each: each,
      sure?: least == 0 and behind.sure?
    }
  end

  # A single character that is repeated fails at once or not at all, if nothing can fail behind it.
  defp steps({_, :infinity}, {1, 0}, %{sure?: true} = behind, _),
    do: {behind.fixed + 1, behind.each}

  defp steps({_, :infinity}, {fixed, each}, behind, true),
    do: {behind.fixed, behind.each + each + fixed + 1}

  # The next character does not tell where it ends. So what is behind it is tried after each character.
  defp steps({_, :infinity}, {fixed, each}, %{each: 0} = behind, false),
    do: {1, behind.fixed + each + fixed + 1}

  defp steps({_, :infinity}, _, _, false), do: throw(:not_bounded)

  defp steps({_, most}, {fixed, each}, behind, true),
    do: {behind.fixed + most * (fixed + 1), behind.each + each}

  defp steps({least, most}, {fixed, each}, behind, false) do
    ways = most - least + 1
    {ways * behind.fixed + most * (fixed + 1), ways * behind.each + each}
  end

  defp choice([items], behind, again?), do: sequence(items, behind, again?)

  defp choice(branches, behind, again?) do
    all = Enum.map(branches, &sequence(&1, behind, again?))
    clear? = behind.sure? or apart?(Enum.map(all, & &1.first))
    if again? and not clear?, do: throw(:not_bounded)
    # If the next character decides, the others are given up at once.
    together = if clear?, do: &Enum.max/1, else: &Enum.sum/1

    %{
      first: all |> Enum.map(& &1.first) |> Enum.reduce(&|||/2),
      fixed: together.(Enum.map(all, & &1.fixed)) + length(all),
      each: together.(Enum.map(all, & &1.each)),
      sure?: Enum.any?(all, & &1.sure?)
    }
  end

  defp apart?([]), do: true
  defp apart?([set | sets]), do: Enum.all?(sets, &((&1 &&& set) == 0)) and apart?(sets)

  # The characters that a group can begin with. One that can be empty must not be repeated.
  defp first(branches) do
    for items <- branches, reduce: 0 do
      set -> set ||| start(items)
    end
  end

  defp start([]), do: throw(:not_bounded)
  defp start([:anchor | items]), do: start(items)
  defp start([{:one, set, {0, _}} | items]), do: set ||| start(items)
  defp start([{:one, set, _} | _]), do: set
  defp start([{:group, branches, {0, _}} | items]), do: first(branches) ||| start(items)
  defp start([{:group, branches, _} | _]), do: first(branches)
end
