defmodule Sequent.ExUnitTest do
  use ExUnit.Case, async: true

  alias Sequent.Check
  alias Sequent.Program
  alias Sequent.Test.Everyday
  alias Sequent.Test.Repository
  alias Sequent.Test.Required

  @moduletag :engine

  @card """
  defmodule Card do
    use Sequent

    @ensures Enum.sum(result) <= limit
    @spec pick([pos_integer()], non_neg_integer()) :: [pos_integer()]
    def pick(sizes, limit)
    def pick([], _), do: []
    def pick([size | rest], limit) when size <= limit, do: [size | pick(rest, limit)]
    def pick([_ | rest], limit), do: pick(rest, limit)

    @ensures result >= x
    @ensures result > x
    @spec up(integer()) :: integer()
    def up(x), do: x

    law clock(name :: String.t()), do: System.get_env(name) == nil
    law other_clock(name :: String.t()), do: System.get_env(name) == nil
  end
  """

  @plain """
  defmodule Plain do
    @spec twice(integer()) :: integer()
    def twice(x), do: x * 2

    @spec fetch!(integer()) :: integer()
    def fetch!(x), do: if(x > 0, do: x, else: raise("no"))
  end
  """

  @tests """
  defmodule CardTest do
    use ExUnit.Case, async: true
    use Sequent.ExUnit, for: Card

    test "an ordinary one", do: assert Card.up(1) == 1
  end

  defmodule PlainTest do
    use ExUnit.Case, async: true
    use Sequent.ExUnit, for: [Plain, Card], allow: [:unknown]
  end

  defmodule StepsTest do
    use ExUnit.Case, async: true
    use Sequent.ExUnit, for: Steps, allow: [:proved_if]
  end
  """

  # That a text split at its commas has a length of zero or more is not seen. The model shows it.
  @steps """
  defmodule Steps do
    @spec count([integer()]) :: integer()
    def count(way), do: way |> Enum.map_join(",", &Integer.to_string/1) |> String.split(",", trim: true) |> length()

    @spec twice([integer()]) :: non_neg_integer()
    def twice(way), do: 2 * count(way)
  end

  defmodule StepsModel do
    @spec count([integer()]) :: non_neg_integer()
    def count([]), do: 0
    def count([_ | rest]), do: 1 + count(rest)
  end
  """

  @settings ~s([accept: [{Card, :clock, 1, :law, "nobody sets it"}], models: [{&Steps.count/1, &StepsModel.count/1}]])

  # The tests of this project are run as a user would run them, in a VM of their own.
  setup_all do
    folder = Path.join(System.tmp_dir!(), "sequent-ex-unit-#{System.unique_integer([:positive])}")
    on_exit(fn -> File.rm_rf!(folder) end)

    Repository.create(folder, [
      {"main", nil,
       %{
         "lib/card.ex" => @card,
         "lib/plain.ex" => @plain,
         "lib/steps.ex" => @steps,
         ".sequent.exs" => @settings,
         "test/test_helper.exs" => "ExUnit.start(seed: 0)\n",
         "test/card_test.exs" => @tests
       }}
    ])

    {output, code} = mix(folder, ["test", "--trace"])
    {without, _} = mix(folder, ["test", "--exclude", "sequent"])

    mistakes =
      for {name, use} <- [
            no_module: "use Sequent.ExUnit, for: Nowhere",
            own_module: "defmodule Here do\nend\nuse Sequent.ExUnit, for: Here",
            nothing: "use Sequent.ExUnit",
            twice: "use Sequent.ExUnit, for: Plain\nuse Sequent.ExUnit, for: Card",
            allowed: "use Sequent.ExUnit, for: Plain, allow: [:refuted]",
            no_claims: "use Sequent.ExUnit, for: Shop.MixProject"
          ],
          into: %{} do
        File.write!(
          Path.join(folder, "test/#{name}_test.exs"),
          "defmodule Wrong do\nuse ExUnit.Case\n#{use}\nend\n"
        )

        {name, "test/#{name}_test.exs"}
      end

    results =
      mistakes
      |> Task.async_stream(fn {name, file} -> {name, mix(folder, ["test", file])} end,
        max_concurrency: 3,
        timeout: :infinity
      )
      |> Map.new(fn {:ok, result} -> result end)

    %{output: output, code: code, without: without, mistakes: results}
  end

  defp mix(folder, arguments) do
    libraries = :code.lib_dir(:sequent) |> to_string() |> Path.dirname()

    System.cmd("mix", arguments,
      cd: folder,
      stderr_to_stdout: true,
      env: [
        {"ERL_LIBS", libraries},
        {"MIX_ENV", "test"},
        {"MIX_BUILD_PATH", nil},
        {"MIX_DEPS_PATH", nil}
      ]
    )
  end

  # The names of the tests that `--trace` shows, and whether they passed.
  defp results(output, module) do
    [_, part] = String.split(output, ~r/^#{module} \[.*\]$/m, parts: 2)
    [part | _] = String.split(part, ~r/^\w+Test \[.*\]$/m)

    ~r/^  \* (?:claim|test) (.*?) \([\d.]+ms\) \[L#\d+\]$(\n\n  \d+\) )?/m
    |> Regex.scan(String.replace(part, ~r/^.*\r(?=  \* )/m, ""))
    |> Map.new(fn
      [_, name] -> {name, :passed}
      [_, name, _] -> {name, :failed}
    end)
  end

  test "each claim is a test, and one that is not proved fails", %{output: output, code: code} do
    assert code != 0

    assert results(output, "CardTest") == %{
             "Card.pick/2 keeps its @ensures" => :failed,
             "Card.pick/2 keeps its @spec" => :passed,
             "Card.pick/2 never raises" => :passed,
             "Card.up/1 keeps its @ensures" => :passed,
             "Card.up/1 keeps its @ensures (2)" => :failed,
             "Card.up/1 keeps its @spec" => :passed,
             "Card.up/1 never raises" => :passed,
             "an ordinary one" => :passed,
             "law clock in Card" => :passed,
             "law other_clock in Card" => :failed
           }
  end

  test "a failure says what the command says, and where", %{output: output} do
    [_, failure] =
      String.split(output, "claim Card.pick/2 keeps its @ensures (CardTest)\n", parts: 2)

    assert failure =~ "     refuted    Card.pick/2 keeps its @ensures"
    assert failure =~ "         Card.pick([1, 1], 1)\n           returned [1, 1]\n"
    assert failure =~ "lib/card.ex:4: Card.pick/2"
  end

  test "several modules, and answers that are allowed", %{output: output} do
    results = results(output, "PlainTest")

    # `fetch!/1` raises on purpose, so that is not asked.
    assert %{
             "Plain.twice/1 never raises" => :passed,
             "Plain.twice/1 keeps its @spec" => :passed,
             "Plain.fetch!/1 keeps its @spec" => :passed,
             "law other_clock in Card" => :passed,
             "Card.pick/2 keeps its @ensures" => :failed
           } = results

    refute is_map_key(results, "Plain.fetch!/1 never raises")
  end

  test "the models of the project are read", %{output: output} do
    assert %{"Steps.twice/1 never raises" => :passed, "Steps.twice/1 keeps its @spec" => :passed} =
             results(output, "StepsTest")
  end

  test "all of them can be left out", %{without: without} do
    # Elixir 1.20 counts the ones that passed.
    assert without =~ ~r/^(Result: 1 passed|.*1 test, 0 failures)/m
    refute without =~ "refuted"
  end

  test "a mistake is reported at its line", %{mistakes: mistakes} do
    for {name, message} <- [
          no_module: "Nowhere is not a module of this project",
          own_module: "Here is not a module of this project",
          nothing: "it takes `for:` with one or several modules",
          twice: "say it once, with a list",
          allowed: "`allow:` is a list of `:proved_if`, `:proved_if_returns`, `:unknown`"
        ] do
      assert {output, code} = mistakes[name]
      assert code != 0
      assert output =~ message
      assert output =~ ~r"test/#{name}_test.exs:\d+"
    end
  end

  test "the claims are known without a proof, in the order of the answers" do
    modules = [Everyday, Required]
    program = Program.new(own: modules)
    {:ok, answers} = Check.run(program, modules, runs: 0, jobs: 4)
    assert Check.claims(program, modules) == Enum.map(answers, & &1.claim)
  end
end
