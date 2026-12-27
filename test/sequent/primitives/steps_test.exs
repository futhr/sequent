defmodule Sequent.Primitives.StepsTest do
  @moduledoc """
  PCRE counts its steps and gives up at a limit that one can choose. So whether an expression is bounded can be measured, with texts that
  are made to be hard.
  """
  use ExUnit.Case, async: true

  alias Sequent.Check
  alias Sequent.Primitives.Steps
  alias Sequent.Test.Expressions
  alias Sequent.Test.Versions

  doctest Steps

  @bounded [
    {",", []},
    {"\\s+", []},
    {"^\\d{4}-\\d{2}-\\d{2}$", []},
    {"^[^@\\s]+@[^@\\s]+$", []},
    {"^#?([a-f0-9]{6}|[a-f0-9]{3})$", [:caseless]},
    {"\\{\\{(.*?)\\}\\}", [:dotall]},
    {"^(\\w+)=(.*)$", [:multiline]},
    {"\"(?:[^\"\\\\]|\\\\.)*\"", []},
    {"^\\s+|\\s+$", []},
    {"^\\w+(\\.\\w+)*$", []},
    {"(\\d+)\\.(\\d+)\\.(\\d+)(?:-(?<pre>\\w+))?", []},
    {"[]a]+b", []},
    {"[[:alpha:]]+\\d", []}
  ]

  # With a text that needs too many steps.
  @open [
    {"^(a+)+$", [], {"", "a", "!"}},
    {"^(a|a)*$", [], {"", "a", "!"}},
    {"^\\s*(.*?)\\s*$", [], {"", " ", "x\ny"}},
    {"^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", [], {"a@", "a.", " "}},
    {"^(.+)@(.+)$", [], {"", "a@", "\nx"}},
    {".*,.*,.*,x", [], {"", ",", "ax"}},
    {"^(a*b?)*$", [], {"", "a", "!"}},
    {"^(\\w+\\s?)+$", [], {"", "a", "!"}},
    {"^[a]+[A]+[a]+!", [:caseless], {"", "a", "b!"}},
    # Found by the generator, one in 73,000. The last group has to come once, and fails only after its own repetition.
    {"^a{0,4}a+?(?:(a){2,},+)+", [], {"", "a", "\nb,"}}
  ]

  test "what is usual in a program is mostly bounded" do
    for {source, options} <- @bounded,
        do: assert({source, Steps.bounded?(source, options)} == {source, true})
  end

  test "what needs too many steps for some text is not" do
    for {source, options, {first, again, last}} <- @open do
      assert {source, Steps.bounded?(source, options)} == {source, false}
      text = first <> String.duplicate(again, 400) <> last
      assert {source, Expressions.too_many?(source, options, text)} == {source, true}
    end
  end

  test "what is not understood is not bounded" do
    for source <- [
          "(a",
          "a)",
          "[a",
          "a{",
          "a{,3}",
          "a**",
          "a{2}{3}",
          "(?i)a",
          "(?=a)",
          "(a)\\1",
          "\\Qa\\E",
          "\\p{L}",
          "\\x41",
          "(*ANY)a",
          "\\",
          "",
          "(|a)*"
        ],
        do: assert(is_boolean(Steps.bounded?(source, [])))

    for source <- [
          "(a",
          "a)",
          "[a",
          "a**",
          "(?i)a",
          "(?=a)",
          "(a)\\1",
          "\\Qa\\E",
          "\\p{L}",
          "(*ANY)a",
          "\\",
          "(|a)*"
        ],
        do: assert({source, Steps.bounded?(source, [])} == {source, false})

    refute Steps.bounded?("a # b", [:extended])
    refute Steps.bounded?("a", [:unicode, :ucp])
  end

  test "no random expression that is bounded needs more steps than its text allows" do
    :rand.seed(:exsss, {1, 2, 3})

    found =
      for _ <- 1..6_000,
          {source, writer} = Expressions.random(),
          options = Enum.random([[], [], [:caseless], [:multiline], [:dotall]]),
          match?({:ok, _}, :re.compile(source, options)) do
        bounded? = Steps.bounded?(source, options)

        many? =
          writer
          |> Expressions.texts(12)
          |> Enum.any?(&Expressions.too_many?(source, options, &1))

        refute bounded? and many?, "#{source} with #{inspect(options)}"
        {bounded?, many?}
      end

    # Neither kind may be missing, or this test would see nothing.
    assert Enum.count(found, &(&1 == {true, false})) > 1_500
    assert Enum.count(found, &(&1 == {false, true})) > 500
  end

  @source ~S'''
  defmodule Sequent.Test.Steps do
    use Sequent

    @spec words(String.t()) :: [String.t()]
    def words(text), do: String.split(text, ~r/\s+/)

    @spec day?(String.t()) :: boolean()
    def day?(text), do: text =~ ~r/^\d{4}-\d{2}-\d{2}$/

    @spec trimmed(String.t()) :: [String.t()] | nil
    def trimmed(text), do: Regex.run(~r/^\s*(.*?)\s*$/, text)

    @spec evil?(String.t()) :: boolean()
    def evil?(text), do: Regex.match?(~r/^(a+)+$/, text)
  end
  '''

  @tag :engine
  test "a function that uses one is said to return only if it is bounded" do
    {:ok, answers} =
      @source |> Versions.single() |> Check.run([Sequent.Test.Steps], runs: 0, jobs: 2)

    verdicts =
      for %{claim: {kind, {_, name, _}}} = answer <- answers,
          into: %{},
          do: {{name, kind}, {answer.verdict, answer.assumptions}}

    for name <- [:words, :day?],
        kind <- [:never_raises, :keeps_spec],
        do: assert({name, kind, verdicts[{name, kind}]} == {name, kind, {:proved, []}})

    for {name, function} <- [trimmed: {Regex, :run, 2}, evil?: {Regex, :match?, 2}],
        kind <- [:never_raises, :keeps_spec],
        do: assert({:proved_if, [{:returns, ^function, _}]} = verdicts[{name, kind}])
  end
end
