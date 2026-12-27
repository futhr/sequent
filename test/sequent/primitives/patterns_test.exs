defmodule Sequent.Primitives.PatternsTest do
  @moduledoc """
  What is said about `Regex` is on the list of trusted parts. So it is compared with the real functions, for random expressions and for
  texts that are not valid.
  """
  use ExUnit.Case, async: true

  alias Sequent.Primitives.Patterns
  alias Sequent.Primitives.Steps
  alias Sequent.Program
  alias Sequent.State
  alias Sequent.Sweep
  alias Sequent.Types.Form
  alias Sequent.Types.Member

  @moduletag :soundness

  setup_all do
    Code.ensure_loaded!(:re)
    :ok
  end

  @texts [
           "",
           "a",
           "ab",
           "aab",
           "ba-ab",
           "a-b\nab",
           "xyz",
           "é",
           "a1b22",
           <<255>>,
           <<?a, 0xC3>>,
           <<0>>
         ] ++
           ["abababab-ab-1", String.duplicate("ab", 12)]

  @callers ~S'''
  defmodule Sequent.Test.Patterns do
    @spec true_run(String.t()) :: :ok | :blocked
    def true_run(note) do
      case Regex.run(~r/^[a-z]*$/, note) do
        [_] -> :ok
        nil -> :blocked
      end
    end

    @spec true_groups(String.t()) :: {String.t(), String.t()} | :error
    def true_groups(text) do
      case Regex.run(~r/^(\d+)-(\d+)$/, text) do
        [_, year, month] -> {year, month}
        nil -> :error
      end
    end

    @spec true_named(String.t()) :: {String.t(), String.t()} | :error
    def true_named(text) do
      case Regex.named_captures(~r/^(?<year>\d+)-(?<month>\d+)?$/, text) do
        %{"year" => year, "month" => month} -> {year, month}
        nil -> :error
      end
    end

    @spec true_scan(String.t()) :: [String.t()]
    def true_scan(text), do: ~r/\w+/ |> Regex.scan(text) |> Enum.map(&hd/1)
    @spec true_match(String.t()) :: boolean()
    def true_match(text), do: String.match?(text, ~r/a|b/i)
    @spec true_like(String.t()) :: boolean()
    def true_like(text), do: text =~ ~r/a|b/
    @spec true_split(String.t()) :: [String.t()]
    def true_split(text), do: String.split(text, ~r/\s+/)
    @spec true_replace(String.t()) :: String.t()
    def true_replace(text), do: String.replace(text, ~r/[^a-z]+/, "-")

    @spec true_twice(String.t()) :: String.t()
    def true_twice(text) do
      if Regex.match?(~r/(a)|b/, text), do: hd(Regex.run(~r/(a)|b/, text)), else: text
    end

    @spec false_unicode(String.t()) :: boolean()
    def false_unicode(text), do: Regex.match?(~r/^\w+$/u, text)
    @spec false_any(term()) :: boolean()
    def false_any(text), do: Regex.match?(~r/^\w+$/, text)
    @spec false_nil(String.t()) :: String.t()
    def false_nil(text), do: hd(Regex.run(~r/a/, text))
    @spec open_option(String.t(), String.t()) :: String.t()
    def open_option(text, name), do: Regex.replace(~r/a/, text, name)

    @spec false_group(String.t()) :: String.t() | nil
    def false_group(text) do
      case Regex.run(~r/(a)|b/, text) do
        [_, group] -> group
        nil -> nil
      end
    end

    @spec false_optional(String.t()) :: String.t() | nil
    def false_optional(text) do
      with [_, group] <- Regex.run(~r/b(a)?/, text), do: group, else: (nil -> nil)
    end
  end
  '''

  # -- The real functions ------------------------------------------------------------------------

  defp group(size) do
    inner = expression(size - 1)

    Enum.random([
      "(#{inner})",
      "(#{inner})",
      "(?:#{inner})",
      "(?<n#{:rand.uniform(1_000_000)}>#{inner})",
      "(?=#{inner})"
    ])
  end

  defp piece(size) when size > 0 do
    piece =
      if :rand.uniform(2) == 1,
        do: group(size),
        else: Enum.random(["a", "b", ".", "[ab-]", "\\d", "\\w", "\\)", "[)]"])

    piece <> repeated()
  end

  defp piece(_), do: Enum.random(["a", "b", "-", ""])

  # Most pieces come once. Otherwise hardly any expression would be one where each group takes part.
  defp repeated do
    if :rand.uniform(6) == 1,
      do: Enum.random(["?", "*", "{1,2}", "??", "\\E?"]),
      else: Enum.random(["", "", "+", "+?"])
  end

  defp expression(size) do
    pieces = Enum.map_join(1..:rand.uniform(3), fn _ -> piece(size) end)
    if :rand.uniform(12) == 1, do: pieces <> "|" <> piece(size - 1), else: pieces
  end

  defp exported?, do: function_exported?(:re, :import, 1)

  # The value of an expression as the code of a module gives it.
  defp written(source, modifiers) do
    regex = Regex.compile!(source, modifiers)
    exported = if exported?(), do: elem(:re.compile(source, [:export | regex.opts]), 1)
    state = State.new(Program.new())
    fields = [__struct__: Regex, source: source, opts: regex.opts]

    {pairs, state} =
      Enum.map_reduce(fields, state, fn {key, value}, state ->
        {key, state} = State.literal(state, key)
        {value, state} = State.literal(state, value)
        {{key, value}, state}
      end)

    {pattern, state} =
      if exported do
        {argument, state} = State.literal(state, exported)
        Patterns.import(state, argument)
      else
        State.literal(state, regex.re_pattern)
      end

    {key, state} = State.literal(state, :re_pattern)
    {value, state} = State.map(state, [{key, pattern} | pairs])
    {regex, value, state}
  end

  test "random expressions behave as it is said" do
    :rand.seed(:exsss, {1, 2, 3})
    program = Program.new()

    seen =
      for number <- 1..6_000,
          source = expression(3),
          modifiers = Enum.at(["", "i", "x", "m", "s", "U"], rem(number, 6)),
          # The others may stop with an error, see `Sequent.Primitives.Steps`.
          Steps.bounded?(source, []),
          {:ok, _} <- [Regex.compile(source, modifiers)] do
        {regex, value, state} = written(source, modifiers)
        {text, state} = State.fresh(state, :V)
        text = Sequent.Value.new(text)

        for {module, name, arity} = function <- Patterns.functions(),
            arity < 3 or (name == :replace and arity == 3) do
          {put_in, state} = State.literal(state, "x")
          known = arguments(module, value, text, put_in)

          {_, result, _} =
            Patterns.signature(state, function, Enum.take(known, arity))

          for real <- @texts do
            given = apply(module, name, Enum.take(arguments(module, regex, real, "x"), arity))
            assert Member.of?(program, given, {result, Form.scope(:new, module, %{})}) == true
          end
        end

        shaped(regex, source, modifiers)
      end

    seen = List.flatten(seen)
    # Neither kind may be missing.
    assert Enum.count(seen, &(&1 == :each)) > 150
    assert Enum.count(seen, &(&1 == :some)) > 200
  end

  defp arguments(Regex, regex, text, more), do: [regex, text, more]
  defp arguments(String, regex, text, more), do: [text, regex, more]

  defp shaped(regex, source, modifiers) do
    {:ok, {:re_pattern, groups, _, _, _}} = :re.compile(source, regex.opts)
    each? = modifiers != "x" and (groups == 0 or Patterns.each_group?(source))

    for text <- @texts do
      found = Regex.run(regex, text)
      assert found != nil == Regex.match?(regex, text)
      if each? and found, do: assert({source, text, length(found)} == {source, text, groups + 1})
      named = Regex.named_captures(regex, text)
      assert is_map(named) == is_list(found)
      if named, do: assert(Enum.sort(Map.keys(named)) == Enum.sort(Regex.names(regex)))
    end

    if groups > 0, do: if(each?, do: :each, else: :some), else: :none
  end

  test "what no compiler made is not believed" do
    {_, value, state} = written("a(b)", "")
    {text, state} = State.literal(state, "ab")
    assert Patterns.signature(state, {Regex, :match?, 2}, [value, text])

    {source, state} = State.literal(state, "(")
    changed = %{value | known: {:map, %{elem(value.known, 1) | source: source}}}

    if exported?() do
      {:ok, found} = :re.compile("a", [:export])
      {argument, state} = State.literal(state, put_elem(found, 2, "b"))
      assert Patterns.import(state, argument) == nil
    else
      assert Patterns.signature(state, {Regex, :match?, 2}, [changed, text]) == nil
    end

    {pattern, state} = State.literal(state, {:re_pattern, 1, 0, 0, "ab"})
    changed = %{value | known: {:map, %{elem(value.known, 1) | re_pattern: pattern}}}
    assert Patterns.signature(state, {Regex, :match?, 2}, [changed, text]) == nil
  end

  # -- What that is good for ---------------------------------------------------------------------

  @tag :engine
  test "ordinary functions are proved without a condition, and false ones are not" do
    Code.put_compiler_option(:debug_info, true)
    [{module, beam}] = Code.compile_string(@callers)
    program = Program.new(new: [beam], own: [module])
    functions = Sweep.functions(program, [Sequent.Test.Patterns])

    for runs <- [0, 400] do
      {:ok, answers} = Sweep.run(program, functions, runs: runs)

      wrong =
        for %{claim: {:never_raises, {_, name, _}}, verdict: verdict} <- named(answers),
            verdict not in right(name, runs),
            do: {name, verdict}

      assert wrong == []

      specs =
        for %{claim: {:keeps_spec, {_, "true_" <> _, _}}} = answer <- named(answers),
            do: answer.verdict

      assert Enum.uniq(specs) == [:proved]
    end
  end

  # Without runs an answer may name what it takes for granted, such as "if `Regex.match?/2` returns".
  defp right("true_" <> _, _), do: [:proved]
  # `Regex.replace/3` raises for the text `"\\g{"`, which no random input is.
  defp right("open_" <> _, _), do: [:proved_if]
  defp right(_, 0), do: [:unknown, :proved_if]
  defp right(_, _), do: [:refuted]

  defp named(answers) do
    for %{claim: {claim, {module, name, arity}}} = answer <- answers,
        do: %{answer | claim: {claim, {module, "#{name}", arity}}}
  end
end
