defmodule Sequent.CommandTest do
  use ExUnit.Case, async: true

  alias Sequent.Test.Repository

  doctest Sequent.Command
  doctest Sequent.Report
  doctest Sequent.Message

  @old """
  defmodule Shop do
    def total(nil), do: 0
    def total(x), do: x

    def label(amount), do: "\#{amount} EUR"

    def sum([]), do: 0
    def sum([x | rest]), do: x + sum(rest)

    def bill(list), do: {sum(list), 1 + 1}

    def log(x), do: IO.puts([x, "a"])

    def gone(x), do: x
  end
  """

  @new """
  defmodule Shop do
    def total(x), do: if(is_nil(x), do: 0, else: x)

    def label(amount), do: "EUR \#{amount}"

    def sum(list), do: add(list, 0)

    defp add([], sum), do: sum
    defp add([x | rest], sum), do: add(rest, x + sum)

    def bill(list), do: {sum(list), 2}

    def log(x), do: IO.puts([x, "b"])

    def fresh(x), do: x
  end
  """

  @calm "defmodule Calm do\n  @spec twice(integer()) :: integer()\n  def twice(x), do: x * 2\nend\n"
  @calm_too "defmodule Calm do\n  @spec twice(integer()) :: integer()\n  def twice(x) do\n    y = x * 2\n    y\n  end\nend\n"

  # One project for all tests. Each `mix sequent` runs as a user would run it, in a VM of its own.
  setup_all do
    folder = Path.join(System.tmp_dir!(), "sequent-command-#{System.unique_integer([:positive])}")
    on_exit(fn -> File.rm_rf!(folder) end)

    Repository.create(folder, [
      {"main", nil, %{"lib/shop.ex" => @old, "lib/calm.ex" => @calm}},
      {"work", 1, %{"lib/shop.ex" => @old, "lib/calm.ex" => @calm}},
      {"broken", nil, %{"lib/shop.ex" => "defmodule Shop do\n  def total(x), do: y\nend\n"}}
    ])

    Repository.git(folder, ["checkout", "--quiet", "work"])
    File.write!(Path.join(folder, "lib/shop.ex"), @new)
    File.write!(Path.join(folder, "lib/calm.ex"), @calm_too)

    # The first run compiles both versions. The others only read them.
    calls = %{
      json: ["--against", "main", "--format", "json"],
      one_file: ["--against", "main", "lib/calm.ex"],
      nowhere: ["--against", "nowhere"],
      broken: ["--against", "broken", "--exact"],
      sweep: ["--sweep", "--all", "--strict", "lib/calm.ex"],
      empty: ["--sweep", "lib/shop.ex"],
      typo: ["--agianst", "main"]
    }

    first = mix(folder, ["--against", "main", "--jobs", "2"])

    results =
      calls
      |> Task.async_stream(fn {name, arguments} -> {name, mix(folder, arguments)} end,
        max_concurrency: 3,
        timeout: 60_000
      )
      |> Map.new(fn {:ok, result} -> result end)

    {:ok, results |> Map.put(:first, first) |> Map.put(:folder, folder)}
  end

  defp mix(folder, arguments) do
    libraries = :code.lib_dir(:sequent) |> to_string() |> Path.dirname()

    System.cmd("mix", ["sequent" | arguments],
      cd: folder,
      stderr_to_stdout: true,
      env: [
        {"ERL_LIBS", libraries},
        {"MIX_ENV", "dev"},
        {"MIX_BUILD_PATH", nil},
        {"MIX_DEPS_PATH", nil}
      ]
    )
  end

  # Without what Mix prints while it compiles.
  defp report({output, code}, first_word) do
    [_, report] = String.split(output, ~r/^(?=#{first_word})/m, parts: 2)
    {report, code}
  end

  test "says what each edit changed, the worst first", %{first: first} do
    assert {report, 1} = report(first, "6 functions edited")

    assert report == """
           6 functions edited, 1 removed: 2 same, 1 same_if, 2 different, 2 open

           different  Shop.gone/1                                        lib/shop.ex:14
             no longer exists

           different  Shop.label/1                                       lib/shop.ex:4
             Shop.label(:<<>>)
               before  returned "<<>> EUR"
               now     returned "EUR <<>>"

           open       Shop.log/1                                         lib/shop.ex:13
             It was not run, because it has effects, or calls something that may have them.
             The proof may need to know more about:
               :io.put_chars/2 at lib/shop.ex:12 before the edit

           open       Shop.sum/1                                         lib/shop.ex:6
             Not a difference: 400 inputs gave the same answer in both versions.
             The proof may need to know more about:
               Shop.sum/1 at lib/shop.ex:8 before the edit
               Shop.add/2 at lib/shop.ex:9

           same_if    Shop.bill/1                                        lib/shop.ex:11
             if Shop.sum/1 behaves as before

           Added: Shop.fresh/1
           """
  end

  test "writes one JSON object per line", %{json: json} do
    {output, 1} = json
    lines = for "{" <> _ = line <- String.split(output, "\n"), do: JSON.decode!(line)
    verdicts = Map.new(lines, &{&1["function"], &1["verdict"]})

    assert verdicts == %{
             "Calm.twice/1" => "proved",
             "Shop.bill/1" => "proved_if",
             "Shop.gone/1" => "refuted",
             "Shop.label/1" => "refuted",
             "Shop.log/1" => "unknown",
             "Shop.sum/1" => "unknown",
             "Shop.total/1" => "proved"
           }

    label = Enum.find(lines, &(&1["function"] == "Shop.label/1"))

    assert label["example"] == %{
             "call" => "Shop.label(:<<>>)",
             "before" => "returned \"<<>> EUR\"",
             "outcome" => "returned \"EUR <<>>\""
           }

    assert %{"file" => "lib/shop.ex", "line" => 4, "claim" => "same"} = label
  end

  test "looks only at the files that are named", %{one_file: file} do
    assert {"1 function edited: 1 same\n", 0} = report(file, "1 function edited")
  end

  test "says why a comparison was not possible", %{nowhere: nowhere, broken: broken, typo: typo} do
    assert {"aborted    Git does not know" <> _, 3} = report(nowhere, "aborted")

    assert {"aborted    The earlier version does not compile." <> rest, 3} =
             report(broken, "aborted")

    assert rest =~ "undefined variable"

    assert {"aborted    Unknown or incomplete option --agianst." <> _, 3} =
             report(typo, "aborted")
  end

  test "sweeps without anything written", %{sweep: sweep, empty: empty} do
    assert {output, 0} = sweep

    assert output =~ """
           proved     Calm.twice/1 keeps its @spec                       lib/calm.ex:3

           proved     Calm.twice/1 never raises                          lib/calm.ex:3
           """

    assert {"Nothing to check: no public function has a @spec.\n", 0} = report(empty, "Nothing")
  end

  test "leaves the project as it was", %{folder: folder} do
    changed = Repository.git(folder, ["status", "--porcelain"]) |> String.split("\n")
    assert Enum.map(changed, &String.trim/1) == ["M lib/calm.ex", "M lib/shop.ex"]
  end

  test "exit codes can be relaxed, but never for a difference" do
    alias Sequent.Answer
    alias Sequent.Command

    nothing = %{edited: [], added: [], removed: [], specs: [], unreadable: []}
    answer = &%Answer{claim: {:same, {A, :b, 0}}, verdict: &1}

    code = fn verdicts, allowed ->
      Command.against_code(nothing, Enum.map(verdicts, answer), allowed)
    end

    assert code.([:proved], []) == 0
    assert code.([:proved, :unknown], []) == 2
    assert code.([:proved, :unknown], ["open"]) == 0
    assert code.([:proved_if, :unknown], ["open"]) == 2
    assert code.([:proved_if, :unknown], ["open", "same_if"]) == 0
    assert code.([:refuted, :aborted], ["open", "same_if"]) == 1
    assert code.([:aborted, :unknown], ["open", "same_if"]) == 3
    assert Command.against_code(%{nothing | removed: [{A, :b, 0}]}, [], ["open"]) == 1
  end
end
