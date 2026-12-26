defmodule Sequent.ReturningTest do
  @moduledoc """
  What is said about library functions that always return is on the list of trusted parts. This runs the real functions.
  """
  use ExUnit.Case, async: true

  alias Sequent.Generate
  alias Sequent.Program
  alias Sequent.Returning
  alias Sequent.Runner
  alias Sequent.Test.Versions
  alias Sequent.Types.Form
  alias Sequent.Types.Member

  @moduletag :soundness

  # Values that somebody forgets: numbers beyond every limit, broken texts, texts that look like a date or an address and are
  # none, and lists that do not end properly inside.
  defp pool do
    [
      0,
      1,
      2,
      -1,
      17,
      36,
      255,
      4_000,
      Integer.pow(2, 64),
      -Integer.pow(2, 64),
      Integer.pow(2, 2_000)
    ] ++
      [
        3.0,
        -0.0,
        1.797e308,
        5.0e-324,
        :a,
        :"",
        nil,
        true,
        :second,
        :default,
        :turkic
      ] ++
      ["", " ", "ab", "é", "e\u0301", "İ", <<0>>, <<255>>, <<0xED, 0xA0, 0x80>>, <<0xC3>>] ++
      [
        "/",
        ".",
        "..",
        "a/b",
        "a.b",
        "a:b",
        "%",
        "%zz",
        "http://[",
        "//[::1",
        "1e",
        "-",
        "1.0e999"
      ] ++
      ["2020-13-45", "2020-01-01T25:00:00Z", "P", "P1Y", "1.2.3-", String.duplicate("a", 500)] ++
      [
        [],
        [1],
        [2, 1],
        [[1], [2]],
        [nil],
        [a: 1],
        [a: 1, a: 2, b: [1 | 2]],
        ["a", "b"],
        ["", <<255>>]
      ] ++
      [
        [{1, 2}],
        %{},
        %{a: 1},
        %{1 => 1.0, 1.0 => 2},
        {},
        {1},
        fn -> 1 end,
        self(),
        make_ref()
      ]
  end

  setup_all do
    program = Program.new()

    said =
      for {module, name, arity} = function <- Returning.all(),
          signature <- Program.signatures(program, {:new, module, name, arity}),
          do: {function, signature}

    %{program: program, said: said ++ Map.to_list(Returning.signatures())}
  end

  test "each function on the list has a `@spec`", %{said: said} do
    named = MapSet.new(said, &elem(&1, 0))
    assert Enum.reject(Returning.all(), &(&1 in named)) == []
  end

  for part <- 0..3 do
    test "they return for random and for odd arguments, part #{part}", %{
      program: program,
      said: said
    } do
      calls =
        for {{module, name, _} = function, {types, result, bounds}} <-
              said |> Enum.sort() |> Enum.drop(unquote(part)) |> Enum.take_every(4),
            scope = Form.scope(:new, module, bounds),
            arguments <- arguments(program, function, Enum.map(types, &{&1, scope})) do
          with {:returned, value} <-
                 Runner.run(fn -> apply(module, name, arguments) end, reductions: 3_000_000),
               true <- Member.of?(program, value, {result, scope}) != false do
            :returned
          else
            other -> {function, arguments, other}
          end
        end

      assert calls |> Enum.reject(&(&1 == :returned)) |> Enum.uniq_by(&elem(&1, 0)) == []
      assert length(calls) > 10_000
    end
  end

  defp arguments(program, function, types) do
    {:ok, random} = Generate.values(program, types, seed: function, count: 200)
    choices = for type <- types, do: Enum.filter(pool(), &(Member.of?(program, &1, type) == true))
    assert {function, false} == {function, [] in choices}

    if Enum.product(Enum.map(choices, &length/1)) <= 1_000 do
      random ++
        List.foldr(choices, [[]], fn choice, rest ->
          for value <- choice, more <- rest, do: [value | more]
        end)
    else
      :rand.seed(:exsss, {:erlang.phash2(function), 1, 1})
      random ++ for _ <- 1..1_000, do: Enum.map(choices, &Enum.random/1)
    end
  end

  # -- What that is good for ---------------------------------------------------------------------

  @callers """
  defmodule Sequent.Test.Returning do
    @spec true_trim(String.t()) :: String.t()
    def true_trim(text), do: String.trim(text)
    @spec true_split(String.t()) :: [String.t()]
    def true_split(text), do: String.split(text, ",")
    @spec true_replace(String.t()) :: String.t()
    def true_replace(text), do: String.replace(text, "a", "b")
    @spec true_keys(map()) :: list()
    def true_keys(map), do: Map.keys(map)
    @spec true_delete(keyword()) :: keyword()
    def true_delete(options), do: Keyword.delete(options, :a)
    @spec true_join([String.t()]) :: String.t()
    def true_join(texts), do: Enum.join(texts, ", ")
    @spec true_path(String.t()) :: String.t()
    def true_path(text), do: Path.basename(text)
    @spec true_self() :: pid()
    def true_self, do: self()
    @spec true_remembered(term()) :: term()
    def true_remembered(key), do: Process.get(key)
    @spec true_each([String.t()]) :: [String.t()]
    def true_each(texts), do: Enum.map(texts, &String.upcase/1)

    @spec false_trim(term()) :: term()
    def false_trim(any), do: String.trim(any)
    @spec false_trim_with(String.t(), String.t()) :: term()
    def false_trim_with(text, part), do: String.trim(text, part)
    @spec false_replace(String.t(), String.t()) :: term()
    def false_replace(text, part), do: String.replace_leading(text, part, "")
    @spec false_number(String.t()) :: integer()
    def false_number(text), do: String.to_integer(text)
    @spec false_join(list()) :: String.t()
    def false_join(list), do: Enum.join(list, ", ")
    @spec false_sine(number()) :: float()
    def false_sine(number), do: :math.sin(number)
    @spec false_later(String.t()) :: integer()
    def false_later(text), do: text |> String.trim() |> String.to_integer()
    @spec false_branch(term()) :: term()
    def false_branch(any), do: if(is_binary(any), do: String.trim(any), else: String.trim(any))
  end
  """

  @tag :engine
  test "a caller is proved without a condition, and only where the arguments fit" do
    program = Program.new(new: Versions.compile(@callers))
    functions = Sequent.Sweep.functions(program, [Sequent.Test.Returning])
    {:ok, answers} = Sequent.Sweep.run(program, functions, jobs: 4, runs: 0)

    # What comes out has the type that is promised as well.
    for %{claim: {:keeps_spec, {_, name, _}}, verdict: verdict} <- answers,
        String.starts_with?("#{name}", "true_"),
        do: assert({name, :proved} == {name, verdict})

    verdicts =
      for %{claim: {:never_raises, {_, name, _}}} = answer <- answers,
          do: {"#{name}", answer.verdict}

    assert length(verdicts) == 18

    for {name, verdict} <- verdicts do
      if String.starts_with?(name, "true_"),
        do: assert({name, :proved} == {name, verdict}),
        else: assert({name, false} == {name, verdict in [:proved]})
    end
  end
end
