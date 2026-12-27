defmodule Sequent.Primitives.Patterns do
  @moduledoc """
  What is known about functions that look for a regular expression in a text.

  Something can be said when the expression stands in the code, as in `~r/^\\d+$/`, and does not use the modifier `u`. Then these functions
  return for every binary. With `u` they raise for a text that is not valid.

  How the result looks can be read from the expression. `Regex.run(~r/(\\d+)-(\\d+)/, text)` gives `nil` or a list of three texts, and
  `Regex.named_captures/2` gives `nil` or a map with the names that are in it. PCRE leaves out groups at the end that took no part, so
  this holds only where each group has to take part. See `each_group?/1`.
  """

  alias Sequent.Primitives.Steps
  alias Sequent.State
  alias Sequent.Term
  alias Sequent.Types
  alias Sequent.Types.Form
  alias Sequent.Value

  @any {:type, 0, :term, []}
  @binary {:type, 0, :binary, []}
  @boolean {:type, 0, :boolean, []}
  @texts {:type, 0, :list, [@binary]}
  @groups {:type, 0, :nonempty_list, [@binary]}
  @maybe {:atom, 0, nil}

  # The arguments with the expression and with the text, and the type of the result. Others have to be a text to put in, or no options.
  @functions %{
    {Regex, :match?, 2} => {0, 1, @boolean},
    {Regex, :named_captures, 2} => {0, 1, @any},
    {Regex, :named_captures, 3} => {0, 1, @any},
    {Regex, :replace, 3} => {0, 1, @binary},
    {Regex, :replace, 4} => {0, 1, @binary},
    {Regex, :run, 2} => {0, 1, {:type, 0, :union, [@maybe, @groups]}},
    {Regex, :run, 3} => {0, 1, {:type, 0, :union, [@maybe, @groups]}},
    {Regex, :scan, 2} => {0, 1, {:type, 0, :list, [@groups]}},
    {Regex, :scan, 3} => {0, 1, {:type, 0, :list, [@groups]}},
    {Regex, :split, 2} => {0, 1, @texts},
    {Regex, :split, 3} => {0, 1, @texts},
    {String, :match?, 2} => {1, 0, @boolean},
    {String, :replace, 3} => {1, 0, @binary},
    {String, :replace, 4} => {1, 0, @binary},
    {String, :split, 2} => {1, 0, @texts},
    {String, :split, 3} => {1, 0, @texts}
  }

  @typedoc """
  An expression that stands in the code: its text, how many groups it has, their names, whether it takes any binary, and whether PCRE is sure to
  reach the end of it.
  """
  @type pattern :: %{
          source: String.t(),
          groups: non_neg_integer(),
          names: [String.t()],
          any?: boolean(),
          bounded?: boolean()
        }

  @doc "The functions about which something is said. For tests."
  @spec functions() :: [mfa()]
  def functions, do: Map.keys(@functions)

  @doc """
  Reads `:re.import/1`. Since Erlang/OTP 28 the compiler puts it around each expression in the code. So what is written once is a new
  expression each time that it is used, and `~r/a/ == ~r/a/` is false.

  `nil` when the argument is not what `:re.compile/2` makes out of an expression.
  """
  @spec import(State.t(), Value.t()) :: {Value.t(), State.t()} | nil
  def import(state, exported) do
    with {:ok, {:re_exported_pattern, _, source, options, _} = found} <- Value.literal(exported),
         %{} = pattern <- compiled(source, options, found) do
      {term, state} = State.new_literal(state, found, exported.term)
      {Value.new(term), put_in(state.equations.patterns[term], pattern)}
    else
      _ -> nil
    end
  end

  # The first bytes of what PCRE makes out of an expression.
  @magic 0x50435245

  @doc """
  Reads an expression in code that was compiled before Erlang/OTP 28. There it is a tuple with the bytes of PCRE.

  It is taken for something new each time, as if it were read by a later version. So what is proved stays true after an upgrade.
  """
  @spec in_code(State.t(), tuple()) :: {Value.t(), State.t()} | nil
  def in_code(state, {:re_pattern, _, _, _, <<@magic::native-32, _::binary>>} = found) do
    cleared = cleared(found)
    {value, state} = State.literal(state, cleared)
    {term, state} = State.new_literal(state, cleared, value.term)
    {Value.new(term), put_in(state.equations.patterns[term], found)}
  end

  def in_code(_, _), do: nil

  @doc """
  The same expression with zeros in the places that PCRE leaves as they were.

  Before Erlang/OTP 28 each name of a group has a place of the same size. What comes after a shorter name is whatever was in the memory
  before, so these bytes differ from one time to the next.
  """
  @spec cleared(term()) :: term()
  def cleared(
        {:re_pattern, groups, unicode, newline,
         <<@magic::native-32, _::binary-size(30), from::native-16, size::native-16,
           count::native-16, _::binary>> = bytes}
      )
      when count > 0 and size > 2 and from + size * count <= byte_size(bytes) do
    names =
      for index <- 0..(count - 1) do
        <<number::binary-size(2), name::binary>> = binary_part(bytes, from + index * size, size)
        [name | _] = :binary.split(name, <<0>>)
        [number, name, :binary.copy(<<0>>, size - 2 - byte_size(name))]
      end

    behind = from + size * count

    parts = [
      binary_part(bytes, 0, from),
      names,
      binary_part(bytes, behind, byte_size(bytes) - behind)
    ]

    {:re_pattern, groups, unicode, newline, IO.iodata_to_binary(parts)}
  end

  def cleared(pattern), do: pattern

  @doc """
  A `@spec` that holds for this call, or `nil`.
  """
  @spec signature(State.t(), mfa(), [Value.t()]) :: Sequent.Reader.signature() | nil
  def signature(state, function, arguments) do
    with {at, _, result} <- @functions[function],
         %{any?: true} <- pattern(state, Enum.at(arguments, at)),
         true <- arguments |> Enum.drop(2) |> Enum.all?(&plain?/1) do
      types = for position <- 0..(length(arguments) - 1), do: type(position, at)
      {types, result, %{}}
    else
      _ -> nil
    end
  end

  @doc """
  Can this call end without a result although its arguments are fine?

  PCRE stops after ten million steps, and since Elixir 1.20.5 that is an error. See `Sequent.Primitives.Steps`.
  """
  @spec gives_up?(State.t(), mfa(), [Value.t()]) :: boolean()
  def gives_up?(state, function, arguments) do
    case @functions[function] do
      {at, _, _} -> match?(%{bounded?: false}, pattern(state, Enum.at(arguments, at)))
      nil -> false
    end
  end

  defp type(position, at), do: if(position < 2 and position != at, do: @binary, else: @any)

  # No options, or a text to put in that does not name a group.
  defp plain?(value) do
    case Value.literal(value) do
      {:ok, []} -> true
      {:ok, text} when is_binary(text) -> not String.contains?(text, "\\")
      _ -> false
    end
  end

  @doc "What the function gives for these arguments, under the condition that it does not fail."
  @spec result(State.t(), mfa(), [Value.t()], Value.t(), Term.t()) :: {Value.t(), State.t()}
  def result(state, {_, name, _} = function, arguments, value, fails)
      when is_map_key(@functions, function) and name in [:match?, :named_captures, :run] do
    {at, text, _} = @functions[function]
    regex = Enum.at(arguments, at)

    if signature(state, function, arguments) do
      {alike, state} = State.alike(state, regex)
      found = [alike.term, Enum.at(arguments, text).term]
      {matches, state} = State.apply_unknown(state, :pattern_matches, :Bool, found)
      given(state, name, {pattern(state, regex), found, matches}, value, fails)
    else
      {value, state}
    end
  end

  def result(state, _, _, value, _), do: {value, state}

  defp given(state, :match?, {_, _, matches}, value, fails) do
    {answer, state} = State.boolean(state, matches)
    same(state, value, answer, fails)
  end

  defp given(state, :named_captures, {pattern, found, matches}, value, fails) do
    {pairs, state} =
      Enum.map_reduce(pattern.names, state, fn name, state ->
        {key, state} = State.literal(state, name)
        {text, state} = text(state, {:named_group, name}, found)
        {{key, text}, state}
      end)

    {map, state} = State.map(state, pairs)
    or_nil(state, matches, map, value, fails)
  end

  defp given(state, :run, {pattern, found, matches}, value, fails) do
    if each_group?(pattern.source) or pattern.groups == 0 do
      {texts, state} =
        Enum.map_reduce(0..pattern.groups, state, &text(&2, {:group, &1}, found))

      {list, state} = State.list(state, texts)
      or_nil(state, matches, list, value, fails)
    else
      {none, state} = State.literal(state, nil)
      nothing = Term.equal(Value.same(value, none), Term.negate(matches))
      {value, State.fact(state, Term.any([fails, nothing]))}
    end
  end

  defp or_nil(state, matches, given, value, fails) do
    {none, state} = State.literal(state, nil)
    {answer, state} = State.choose(state, matches, given, none)
    same(state, value, answer, fails)
  end

  defp same(state, value, answer, fails),
    do: {answer, State.fact(state, Term.any([fails, Value.same(value, answer)]))}

  defp text(state, group, found) do
    {number, state} = State.apply_unknown(state, group, :Int, found)
    text = Value.new({:B, [number]})
    {allowed, state} = Types.assume(state, {@binary, Form.scope(:new, String, %{})}, text)
    {text, State.fact(state, allowed)}
  end

  # -- Expressions -------------------------------------------------------------------------------

  # The struct has to hold what the compiler makes, because anybody can write one by hand.
  defp pattern(state, %Value{known: {:map, %{__struct__: name, re_pattern: found} = fields}}) do
    case {Value.literal(name), Value.literal(found)} do
      {{:ok, Regex}, {:ok, compiled}} -> written(fields, compiled)
      {{:ok, Regex}, :error} -> imported(fields, state.equations.patterns[found.term])
      _ -> nil
    end
  end

  defp pattern(_, _), do: nil

  defp imported(fields, found) when is_tuple(found), do: written(fields, found)
  defp imported(_, pattern), do: pattern

  defp written(%{source: source, opts: options}, found) do
    with {:ok, source} <- Value.literal(source),
         {:ok, options} <- Value.literal(options),
         do: compiled(source, options, found),
         else: (_ -> nil)
  end

  defp written(_, _), do: nil

  defp compiled(source, options, found) when is_binary(source) and is_list(options) do
    with {:ok, again} <- :re.compile(source, options),
         true <- cleared(again) == cleared(found),
         {:ok, {:re_pattern, groups, unicode, _, _} = pattern} <-
           :re.compile(source, List.delete(options, :export)),
         {:namelist, names} <- :re.inspect(pattern, :namelist) do
      %{
        source: if(:extended in options, do: "(?x)" <> source, else: source),
        groups: groups,
        names: names,
        bounded?: Steps.bounded?(source, options),
        any?: unicode == 0 and :unicode not in options and not String.contains?(source, "(*")
      }
    else
      _ -> nil
    end
  rescue
    _ -> nil
  end

  defp compiled(_, _, _), do: nil

  @doc """
  Does each group of this expression take part in every match?

  This says yes only for simple expressions: without a choice, without a repetition or a `?` after a group, and without any of the special
  groups except for `(?:` and the ones with a name.

      iex> Enum.map([~S/(\\d+)-(\\d+)/, "(?<name>a+)", "(a)?b", "(a)|b", "(a)*"], &Sequent.Primitives.Patterns.each_group?/1)
      [true, true, false, false, false]
  """
  @spec each_group?(String.t()) :: boolean()
  def each_group?(source) do
    plain = String.replace(source, ~r/\(\?:|\(\?P?<[A-Za-z_]\w*>/, "(")
    not String.contains?(plain, ["|", "(?", ")?", ")*", "){", "\\E", "\\Q"])
  end
end
