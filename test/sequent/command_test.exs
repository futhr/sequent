defmodule Sequent.CommandTest do
  use ExUnit.Case, async: true

  alias Sequent.Test.Repository

  doctest Sequent.Command
  doctest Sequent.Explanation
  doctest Sequent.Report
  doctest Sequent.Message
  doctest Sequent.Project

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

  @depot """
  defmodule Depot do
    def fetch(1), do: {:error, :late}
    def fetch(2), do: :gone
    def fetch(n), do: {:ok, n}

    def show(n) do
      case fetch(n) do
        {:ok, found} -> found
        {:error, _} -> 0
      end
    end

    def count(n) do
      case fetch(n) do
        {:ok, found} -> found
        _ -> 0
      end
    end
  end
  """

  # Sequent does not follow the text, so it does not know that this is a number of at least 0.
  @geo """
  defmodule Geo do
    @spec steps([integer()]) :: integer()
    def steps(way), do: way |> Enum.map_join(",", &Integer.to_string/1) |> String.split(",", trim: true) |> length()

    @spec back_and_forth([integer()]) :: non_neg_integer()
    def back_and_forth(way), do: 2 * steps(way)
  end

  defmodule GeoModel do
    @spec steps([integer()]) :: non_neg_integer()
    def steps([]), do: 0
    def steps([_ | rest]), do: 1 + steps(rest)
  end
  """

  @calm "defmodule Calm do\n  @spec twice(integer()) :: integer()\n  def twice(x), do: x * 2\nend\n"
  @calm_too "defmodule Calm do\n  @spec twice(integer()) :: integer()\n  def twice(x) do\n    y = x * 2\n    y\n  end\nend\n"

  @card """
  defmodule Card do
    use Sequent

    @ensures Enum.sum(result) <= limit
    @spec pick([pos_integer()], non_neg_integer()) :: [pos_integer()]
    def pick(sizes, limit)
    def pick([], _), do: []
    def pick([size | rest], limit) when size <= limit, do: [size | pick(rest, limit)]
    def pick([_ | rest], limit), do: pick(rest, limit)

    @requires part != 0
    @ensures result * part == amount
    @spec share(integer(), integer()) :: integer()
    def share(amount, part), do: div(amount, part)

    law joining_adds_up(a :: [integer()], b :: [integer()]) do
      Enum.sum(a ++ b) == Enum.sum(a) + Enum.sum(b)
    end

    law order_does_not_matter(a :: list(), b :: list()), do: a ++ b == b ++ a

    law clock(name :: String.t()), do: System.get_env(name) == nil
  end
  """

  @careless "defmodule Careless do\n  def half(x), do: Card.share(x, 2)\nend\n"

  # The law needs something that Sequent does not know, so it stays open.
  @steady """
  defmodule Steady do
    use Sequent, check: :contracts

    @ensures result == x
    @spec same(integer()) :: integer()
    def same(x), do: x

    law clock(name :: String.t()), do: System.get_env(name) == nil
  end
  """

  @accepting """
  [
    accept: [
      {Steady, :clock, 1, :law, "nobody sets a variable with such a name"}
    ]
  ]
  """

  @grown_old """
  [
    accept: [
      {Steady, :clock, 1, :law, "nobody sets a variable with such a name"},
      {Steady, :same, 1, :ensures, "too hard"},
      {Steady, :removed, 2, :law, "too hard"},
      {Card, :pick, 2, :ensures, "about a file that was not named"}
    ]
  ]
  """

  @blind """
  defmodule Blind do
    use Sequent
    @compile {:debug_info, false}

    @ensures result > x
    @spec next(integer()) :: integer()
    def next(x) do
      unused = x
      x - 1
    end
  end
  """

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

    # This module is new, so it does not matter for the comparison.
    File.write!(Path.join(folder, "lib/card.ex"), @card)
    File.write!(Path.join(folder, "lib/careless.ex"), @careless)

    # These commands share a compiled fixture.
    calls = %{
      json: ["--against", "main", "--format", "json"],
      one_file: ["--against", "main", "lib/calm.ex"],
      nowhere: ["--against", "nowhere"],
      broken: ["--against", "broken", "--exact"],
      sweep: ["--sweep", "--all", "--strict", "lib/calm.ex"],
      empty: ["--sweep", "lib/shop.ex"],
      check: [],
      check_calm: ["lib/calm.ex"],
      check_json: ["--format", "json", "--all"],
      explain: ["--explain", "Card.share/2"],
      explain_law: ["--explain", "Card.clock"],
      explain_calm: ["--explain", "Calm"],
      explain_json: ["--explain", "Card", "--format", "json"],
      explain_nothing: ["--explain", "Card.nothing"],
      explain_nowhere: ["--explain", "Cards.share"],
      typo: ["--agianst", "main"],
      watch_two: ["--watch", "--against", "main"]
    }

    first = mix(folder, ["--against", "main", "--jobs", "2"])

    results =
      calls
      |> Task.async_stream(fn {name, arguments} -> {name, mix(folder, arguments)} end,
        max_concurrency: 3,
        timeout: :infinity
      )
      |> Map.new(fn {:ok, result} -> result end)

    # A fresh run replaces the BEAM files. Wait for all readers to finish.
    results = Map.put(results, :fresh, mix(folder, ["--fresh"]))
    accepting = with_settings(folder)
    unhandled = with_depot(folder)
    models = with_models(folder)
    blind = with_blind(folder)

    both = fn -> for arguments <- [[], ["--against", "main"]], do: mix(folder, arguments) end
    both.()
    kept = File.read!(Path.join(folder, "_build/sequent/answers"))
    again = both.()

    {:ok,
     Map.merge(results, %{
       first: first,
       folder: folder,
       again: again,
       kept: kept,
       accepting: accepting,
       unhandled: unhandled,
       models: models,
       blind: blind
     })}
  end

  defp with_settings(folder) do
    settings = Path.join(folder, ".sequent.exs")
    module = Path.join(folder, "lib/steady.ex")
    File.write!(module, @steady)
    open = mix(folder, ["lib/steady.ex"])

    [accepted, grown_old, wrong] =
      for text <- [@accepting, @grown_old, "[accept: File.rm_rf!(\"lib\")]"] do
        File.write!(settings, text)
        {mix(folder, ["lib/steady.ex"]), mix(folder, ["lib/steady.ex", "--format", "json"])}
      end

    File.rm!(settings)
    File.rm!(module)
    %{open: open, accepted: accepted, grown_old: grown_old, wrong: wrong}
  end

  defp with_depot(folder) do
    module = Path.join(folder, "lib/depot.ex")
    File.write!(module, @depot)

    [plain, lost, json] =
      for more <- [[], ["--lost-errors"], ["--lost-errors", "--format", "json"]],
          do: mix(folder, ["--sweep", "--strict", "lib/depot.ex" | more])

    File.rm!(module)
    %{plain: plain, lost: lost, json: json}
  end

  # The same command each time. Only the files change.
  defp with_models(folder) do
    settings = Path.join(folder, ".sequent.exs")
    module = Path.join(folder, "lib/geo.ex")
    run = fn more -> mix(folder, ["--sweep", "--strict", "--all", "lib/geo.ex" | more]) end
    right = "[models: [{&Geo.steps/1, &GeoModel.steps/1}]]"

    pack = """
    defmodule GeoPack do
      use Sequent.Extension, models: [{&Geo.steps/1, &GeoModel.steps/1}]
    end
    """

    File.write!(module, @geo <> "\n" <> pack)
    without = run.([])
    File.write!(settings, right)
    named = run.([])
    File.write!(settings, "[extensions: [GeoPack]]")
    extended = run.([])
    File.write!(settings, "[extensions: [GeoPack], models: [{&Geo.steps/1, &GeoModel.steps/1}]]")
    duplicate = run.([])
    File.write!(settings, right)
    File.write!(module, String.replace(@geo, "do: 1 + steps(rest)", "do: 2 + steps(rest)"))
    # A file that is changed twice within a second looks the same to Mix.
    File.touch!(module, System.os_time(:second) + 5)
    changed = run.([])
    json = run.(["--format", "json"])
    File.write!(settings, String.replace(right, "GeoModel.steps", "GeoModel.step"))
    typo = run.([])

    File.rm!(settings)
    File.rm!(module)

    %{
      without: without,
      named: named,
      extended: extended,
      duplicate: duplicate,
      changed: changed,
      json: json,
      typo: typo
    }
  end

  # The first run compiles the module, which makes Mix and the compiler talk.
  defp with_blind(folder) do
    module = Path.join(folder, "lib/blind.ex")
    File.write!(module, @blind)
    named = &["lib/blind.ex" | &1]
    json = apart(folder, named.(["--format", "json"]))

    [plain, allowed, sweep, explain] =
      for arguments <- [
            named.([]),
            named.(["--allow", "unknown"]),
            named.(["--sweep", "--strict"]),
            ["--explain", "Blind.next"]
          ],
          do: mix(folder, arguments)

    File.rm!(module)
    wrong = apart(folder, ["--against", "nowhere", "--format", "json"])

    %{
      json: json,
      plain: plain,
      allowed: allowed,
      sweep: sweep,
      explain: explain,
      wrong: wrong
    }
  end

  defp mix(folder, arguments),
    do: System.cmd("mix", ["sequent" | arguments], [stderr_to_stdout: true] ++ settings(folder))

  @tag :tmp_dir
  test "SQ09-R33 SQ09-R34 a patch cannot quietly replace the claims", %{tmp_dir: dir} do
    source = """
    defmodule Fees do
      use Sequent
      @type cents :: non_neg_integer()
      @requires fee <= price
      @ensures result + fee == price
      @spec net(cents(), cents()) :: cents()
      def net(price, fee), do: price - fee
    end
    """

    Repository.create(dir, [{"main", nil, %{"lib/fees.ex" => source}}])
    args = ~w(--format json --fresh --jobs 1)
    {output, _, 0} = apart(dir, args)
    assert %{"claims_digest" => digest, "claims_match" => nil} = summary(output)
    assert digest =~ ~r/^[0-9a-f]{64}$/
    expected = ["--expect-claims", digest | ~w(--format json --jobs 4)]
    path = Path.join(dir, "lib/fees.ex")

    File.write!(path, "\n" <> String.replace(source, "price - fee", "price + (-fee)"))
    assert {output, _, 0} = apart(dir, expected)
    assert %{"claims_match" => true, "claims_digest" => ^digest} = summary(output)

    for {original, edit} <- [
          {"result + fee == price", "result <= price"},
          {"@ensures result + fee == price", ""},
          {"fee <= price", "fee < price"},
          {"net(cents(), cents())", "net(cents(), 0..5)"},
          {"non_neg_integer()", "0..100"}
        ] do
      File.write!(path, String.replace(source, original, edit))
      assert {output, _, 2} = apart(dir, expected)
      assert %{"claims_match" => false, "verdicts" => %{"proved" => _}} = summary(output)
    end

    File.write!(path, "defmodule Fees do\nend\n")
    assert {output, _, 2} = apart(dir, expected)
    assert %{"claims_match" => false, "claims_digest" => nil, "verdicts" => %{}} = summary(output)
    assert {text, 2} = mix(dir, ["--expect-claims", digest])
    assert text =~ "No claims"
    assert {_, _, 0} = apart(dir, args)

    File.write!(path, String.replace(source, "price - fee", "price + fee"))
    assert {output, _, 1} = apart(dir, expected)
    assert %{"claims_match" => true, "verdicts" => %{"refuted" => 1}} = summary(output)

    File.write!(Path.join(dir, ".sequent.exs"), "[allow: [:unknown]]")
    assert {output, _, 3} = apart(dir, expected)
    assert %{"kind" => "usage"} = summary(output)
  end

  test "SQ09-R34 a digest only applies to a contract check without exceptions" do
    expected = ["--expect-claims", String.duplicate("a", 64)]
    assert {:error, _} = Sequent.Command.parse(["--expect-claims", ""])

    for other <- [
          ~w(--against main),
          ~w(--explain X),
          ~w(--sweep),
          ~w(--watch),
          ~w(--allow unknown)
        ] do
      assert {:error, _} = Sequent.Command.parse(expected ++ other)
    end
  end

  @tag :tmp_dir
  test "SQ09-R35 SQ09-R36 a joint edit to the reference and candidate fails review", %{
    tmp_dir: dir
  } do
    guide = File.read!("guides/reviewing-agent-changes.md")

    [_, original, candidate] =
      Regex.run(~r/```elixir\n(.*?)\n(defmodule PrintDesk do.*?)```/s, guide)

    files = %{"lib/original.ex" => original, "lib/print_desk.ex" => candidate}
    Repository.create(dir, [{"main", nil, files}])
    check = ~w(--fresh --format json lib/print_desk.ex)
    pinned = ~w(--pin-module PrintDesk.Original) ++ check
    assert {output, _, 0} = apart(dir, pinned)
    assert %{"claims_digest" => digest, "verdicts" => %{"proved" => 1}} = summary(output)
    expect = ["--expect-claims", digest]

    File.write!(
      Path.join(dir, "lib/print_desk.ex"),
      String.replace(candidate, "do: 20", "do: 21")
    )

    assert {output, _, 1} = apart(dir, expect ++ pinned)
    assert %{"claims_match" => true, "verdicts" => %{"refuted" => 1}} = summary(output)
    assert output =~ "PrintDesk.approved_change(true, false, 21, :approve)"

    for {file, source} <- files do
      File.write!(Path.join(dir, file), String.replace(source, "10", "11"))
    end

    assert {output, _, 2} = apart(dir, expect ++ pinned)
    assert %{"claims_match" => false, "verdicts" => %{"proved" => 1}} = summary(output)

    for {file, source} <- files, do: File.write!(Path.join(dir, file), source)
    assert {output, _, 2} = apart(dir, expect ++ check)
    assert %{"claims_match" => false} = summary(output)
    assert {output, _, 0} = apart(dir, expect ++ pinned)
    assert %{"claims_match" => true} = summary(output)

    assert {output, _, 3} = apart(dir, ~w(--pin-module PrintDesk.Missing) ++ check)
    assert %{"kind" => "usage"} = summary(output)
    File.write!(Path.join(dir, ".sequent.exs"), "[allow: [:unknown]]")
    assert {output, _, 3} = apart(dir, pinned)
    assert %{"kind" => "usage"} = summary(output)
  end

  defp summary(output) do
    output |> String.split("\n", trim: true) |> List.last() |> JSON.decode!()
  end

  # Standard output, standard error, and the exit code.
  defp apart(folder, arguments) do
    errors = Path.join(folder, "_build/errors")
    File.mkdir_p!(Path.dirname(errors))
    script = ~s(exec mix sequent "$@" 2> "$0")
    {output, code} = System.cmd("sh", ["-c", script, errors | arguments], settings(folder))
    {output, File.read!(errors), code}
  end

  defp settings(folder) do
    libraries = :code.lib_dir(:sequent) |> to_string() |> Path.dirname()

    [
      cd: folder,
      env: [
        {"ERL_LIBS", libraries},
        {"MIX_ENV", "dev"},
        {"MIX_BUILD_PATH", nil},
        {"MIX_DEPS_PATH", nil}
      ]
    ]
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
             Shop.label(0)
               before  returned "0 EUR"
               now     returned "EUR 0"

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

           Added: Card.pick/2, Card.share/2, Careless.half/1, Shop.fresh/1

           Proofs by cvc5 1.5.0, each checked by Ethos 0.3.0
           """
  end

  test "writes one JSON object per line", %{json: json} do
    {output, 1} = json
    lines = for "{" <> _ = line <- String.split(output, "\n"), do: JSON.decode!(line)

    assert {%{"claim" => "run", "question" => "against", "commit" => commit}, lines} =
             List.pop_at(lines, -1)

    assert commit =~ ~r/^[0-9a-f]{40}$/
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
             "call" => "Shop.label(0)",
             "before" => "returned \"0 EUR\"",
             "outcome" => "returned \"EUR 0\""
           }

    assert %{"file" => "lib/shop.ex", "line" => 4, "claim" => "same"} = label
  end

  test "looks only at the files that are named", %{one_file: file} do
    assert {"1 function edited: 1 same\n" <> _, 0} = report(file, "1 function edited")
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

  test "lists what no clause takes, and errors that get lost when asked for", %{unhandled: found} do
    assert {report, 0} = report(found.plain, "No clause")

    assert report == """
           No clause takes this, and it can come back (experimental):
             Depot.show/1, in the `case` at lib/depot.ex:7
               :gone   Depot.fetch/1 returns it at lib/depot.ex:3
           Nothing to check: no public function has a @spec.
           """

    assert {report, 0} = report(found.lost, "Only")

    assert report == """
           Only the last clause takes this error, and the reason is lost (experimental):
             Depot.count/1, in the `case` at lib/depot.ex:14
               {:error, :late}   Depot.fetch/1 returns it at lib/depot.ex:2
           Nothing to check: no public function has a @spec.
           """

    assert {output, 0} = found.json
    objects = for "{" <> _ = line <- String.split(output, "\n"), do: JSON.decode!(line)

    assert [%{"kind" => "missing_answer", "line" => 7}, %{"kind" => "lost_error"} = lost, run] =
             objects

    assert %{"claim" => "run", "question" => "sweep", "verdicts" => %{}} = run

    assert lost["results"] == [
             %{
               "result" => "{:error, :late}",
               "from" => "Depot.fetch/1",
               "says" => "code",
               "file" => "lib/depot.ex",
               "line" => 2
             }
           ]
  end

  test "reads a model in place of a function, and takes everything back when it is wrong", %{
    models: models
  } do
    assert {output, 2} = models.without
    assert output =~ "proved_if_returns Geo.back_and_forth/1 keeps its @spec"
    refute output =~ "Models from"

    assert {extension, 2} = models.extended
    assert extension =~ "proved_if  Geo.back_and_forth/1 keeps its @spec"
    assert extension =~ "Geo.steps/1 behaves like its model GeoModel.steps/1"
    assert {error, 3} = models.duplicate
    assert error =~ "two models"
    assert {output, 2} = models.named
    assert output =~ ~r"proved_if  Geo.back_and_forth/1 keeps its @spec +lib/geo.ex:6"

    assert output =~ """
           Models from .sequent.exs:
             Geo.steps/1 behaves like its model GeoModel.steps/1
               Both gave the same for 400 random inputs.
           """

    assert {output, 1} = models.changed
    assert output =~ ~r"unknown    Geo.back_and_forth/1 keeps its @spec +lib/geo.ex:6"

    assert output =~ """
             A proof was found, but it takes something for granted that is wrong:
               Geo.steps/1 behaves like its model GeoModel.steps/1
           """

    assert output =~ """
               Geo.steps([0])
                 returned 1
               GeoModel.steps([0])
                 returned 2
             Nothing leans on this model until that is repaired.
           """

    assert {output, 1} = models.json
    objects = for "{" <> _ = line <- String.split(output, "\n"), do: JSON.decode!(line)

    assert %{"result" => "differ", "example" => %{"call" => "Geo.steps([0])"}} =
             Enum.find(objects, &(&1["claim"] == "model"))

    assert {output, 3} = models.typo
    assert output =~ ".sequent.exs:1: there is no public function GeoModel.step/1."
  end

  test "checks what is written", %{check: check, check_calm: calm, check_json: json} do
    assert {report, 1} = report(check, "refuted")

    assert report == """
           refuted    Card.pick/2 keeps its @ensures                     lib/card.ex:4
               Enum.sum(result) <= limit
             is false for
               Card.pick([1, 1], 1)
                 returned [1, 1]

           refuted    Card.share/2 keeps its @ensures                    lib/card.ex:12
               result * part == amount
             is false for
               Card.share(1, 2)
                 returned 0

           refuted    law order_does_not_matter in Card                  lib/card.ex:20
               a ++ b == b ++ a
             is false for
               a = [0]
               b = [1]

           unknown    law clock in Card                                  lib/card.ex:22
               System.get_env(name) == nil
             It was not run and not proved, because it uses System.get_env/1.
             A contract or a law can only use pure functions.

           laws                1 proved, 1 refuted, 1 unknown
           keeps its @ensures  2 refuted
           never raises        2 proved
           keeps its @spec     2 proved

           Not checked: whether these calls keep a @requires.
             Card.share/2 from Careless.half/1

           Proofs by cvc5 1.5.0, each checked by Ethos 0.3.0
           """

    assert {"Nothing is written yet" <> _, 0} = report(calm, "Nothing")

    {output, 1} = json
    lines = for "{" <> _ = line <- String.split(output, "\n"), do: JSON.decode!(line)
    assert length(lines) == 10

    assert %{"claim" => "run", "exit_code" => 1, "verdicts" => verdicts} = List.last(lines)
    assert verdicts == %{"proved" => 5, "refuted" => 3, "unknown" => 1}

    assert %{"verdict" => "proved", "text" => "Enum.sum(a ++ b) == Enum.sum(a) + Enum.sum(b)"} =
             Enum.find(lines, &(&1["function"] == "Card.joining_adds_up/2"))
  end

  test "explains one function, one law or one module", context do
    assert {report, 0} = report(context.explain, "refuted")

    assert report == """
           refuted    Card.share/2 keeps its @ensures                    lib/card.ex:12
               result * part == amount
             is false for
               Card.share(1, 2)
                 returned 0
             Either the code is wrong, or what is claimed about it.
             Next: change the code or the claim. The next run tries this very call first.

           proved     Card.share/2 keeps its @spec                       lib/card.ex:14
             This is proved. It holds for every allowed input.

           proved     Card.share/2 never raises                          lib/card.ex:14
             This is proved. It holds for every allowed input.

           Proofs by cvc5 1.5.0, each checked by Ethos 0.3.0
           """

    assert {"unknown    law clock in Card" <> law, 0} = report(context.explain_law, "unknown")
    assert law =~ "Sequent could not decide this."
    assert law =~ "Next: pass the value in as an argument"

    # Nothing is written in this one, so it is what a sweep says.
    assert {calm, 0} = report(context.explain_calm, "proved")
    assert calm =~ "Calm.twice/1 never raises" and calm =~ "Calm.twice/1 keeps its @spec"

    {output, 0} = context.explain_json
    assert length(for "{" <> _ = line <- String.split(output, "\n"), do: JSON.decode!(line)) == 10

    assert {"aborted    There is nothing to say about Card.nothing." <> _, 3} =
             report(context.explain_nothing, "aborted")

    assert {"aborted    There is no module for Cards.share." <> _, 3} =
             report(context.explain_nowhere, "aborted")
  end

  test "says so when a module does not hold its code", %{blind: blind} do
    assert {report, 2} = report(blind.plain, "unknown")

    assert report == """
           unknown    Blind                                              lib/blind.ex
             The compiled module does not hold its code.
             Nothing can be said about it, and a contract or a law in it is not seen.
             Next: compile it with `debug_info: true`. Look for `debug_info` in `elixirc_options` of mix.exs and in `@compile`.
           """

    assert {_, 0} = blind.allowed
    assert {"unknown    Blind  " <> _, 2} = report(blind.sweep, "unknown")
    assert {"unknown    Blind  " <> _, 0} = report(blind.explain, "unknown")
  end

  test "writes nothing but objects to standard output with JSON", %{blind: blind} do
    {output, errors, code} = blind.json
    assert [module, run] = output |> String.split("\n", trim: true) |> Enum.map(&JSON.decode!/1)

    assert %{"claim" => "readable", "module" => "Blind", "verdict" => "unknown"} = module
    assert %{"kind" => "unsupported", "file" => "lib/blind.ex"} = module
    assert %{"claim" => "run", "question" => "check", "verdicts" => %{}} = run
    assert %{"exit_code" => ^code, "runs" => 400, "environment" => "dev"} = run
    assert %{"engine" => "cvc5 1.5.0", "checker" => "ethos 0.3.0"} = run
    assert run["elixir"] == System.version() and run["otp"] == System.otp_release()
    assert code == 2

    assert errors =~ "Compiling" and errors =~ "variable \"unused\" is unused"

    {output, errors, 3} = blind.wrong
    assert [run] = output |> String.split("\n", trim: true) |> Enum.map(&JSON.decode!/1)
    assert %{"claim" => "run", "verdict" => "aborted", "kind" => "usage", "exit_code" => 3} = run
    assert run["message"] =~ "Git does not know"
    assert errors =~ "aborted    Git does not know"
  end

  test "a mistake in Sequent is not taken for one in the project" do
    test = self()

    say = fn text ->
      text = IO.iodata_to_binary(text)
      send(test, {:said, text})
      if text =~ "--agianst", do: raise("no room")
    end

    assert Sequent.Command.run(["--agianst", "main"], fn _ -> flunk("no output") end, say) == 3
    assert_received {:said, "aborted    Unknown or incomplete option --agianst." <> _}
    assert_received {:said, "aborted    Sequent itself failed. This says nothing about" <> why}
    assert why =~ "(RuntimeError) no room" and why =~ "command_test.exs"
  end

  test "lives with what the project accepts, and says when that is not needed any more",
       context do
    %{open: open, accepted: accepted, grown_old: grown_old, wrong: wrong} = context.accepting

    assert {"unknown    law clock in Steady" <> _, 2} = report(open, "unknown")

    {text, json} = accepted
    assert {report, 0} = report(text, "laws")

    assert report == """
           laws                1 unknown
           keeps its @ensures  1 proved

           Accepted in .sequent.exs: 1

           Proofs by cvc5 1.5.0, each checked by Ethos 0.3.0
           """

    assert {output, 0} = json

    assert [%{"accepted" => "nobody sets" <> _}] =
             for("{" <> _ = line <- lines(output), line =~ "clock", do: JSON.decode!(line))

    {text, json} = grown_old
    assert {report, 2} = report(text, "Accepted")

    assert report == """
           Accepted in .sequent.exs: 1

           Not needed any more, so take it out:
             .sequent.exs:4  Steady.same/1 keeps its @ensures: this is proved now
             .sequent.exs:5  law removed in Steady: this does not exist

           Proofs by cvc5 1.5.0, each checked by Ethos 0.3.0
           """

    assert {output, 2} = json
    run = for("{" <> _ = line <- lines(output), do: JSON.decode!(line)) |> List.last()

    assert %{"claim" => "run", "accepted" => 1, "not_needed" => [proved, gone]} = run
    assert %{"claim" => "ensures", "because" => "proved", "line" => 4} = proved
    assert %{"function" => "Steady.removed/2", "because" => "gone", "line" => 5} = gone

    assert {{output, 3}, {_, 3}} = wrong
    assert output =~ "aborted    .sequent.exs:1: this is code."
    assert File.dir?(Path.join(context.folder, "lib"))
  end

  defp lines(output), do: String.split(output, "\n")

  test "says the same with and without earlier answers", context do
    %{first: first, check: check, fresh: fresh, again: again, kept: kept} = context
    [check_again, first_again] = again
    assert report(check_again, "refuted") == report(check, "refuted")
    assert report(fresh, "refuted") == report(check, "refuted")
    assert report(first_again, "6 functions edited") == report(first, "6 functions edited")

    # Nothing new was asked, so the same is kept as before.
    answers = fn text ->
      text |> :erlang.binary_to_term() |> elem(3) |> MapSet.new(&elem(&1, 0))
    end

    now = File.read!(Path.join(context.folder, "_build/sequent/answers"))
    assert MapSet.equal?(answers.(now), answers.(kept))
  end

  test "leaves the project as it was", %{folder: folder} do
    changed = Repository.git(folder, ["status", "--porcelain"]) |> String.split("\n")

    assert Enum.map(changed, &String.trim/1) ==
             ["M lib/calm.ex", "M lib/shop.ex", "?? lib/card.ex", "?? lib/careless.ex"]
  end

  test "watching goes with one version only", %{watch_two: watch} do
    assert {"aborted    --watch goes alone or with --sweep." <> _, 3} = report(watch, "aborted")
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
