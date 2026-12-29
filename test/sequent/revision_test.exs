defmodule Sequent.RevisionTest do
  use ExUnit.Case, async: true

  alias Sequent.Against.Changes
  alias Sequent.Program
  alias Sequent.Reader
  alias Sequent.Revision
  alias Sequent.Test.Repository

  @moduletag :tmp_dir

  defp source(body), do: %{"lib/shop.ex" => "defmodule Shop do\n  def value, do: #{body}\nend\n"}

  defp value([binary]) do
    {:ok, module} = Reader.beam(binary)
    assert [{_, [], [], value}] = module.clauses[{:value, 0}]
    value
  end

  # Everything that a comparison must leave as it is.
  defp state(folder) do
    for arguments <- [
          ["status", "--porcelain"],
          ["worktree", "list"],
          ["stash", "list"],
          ["for-each-ref"],
          ["ls-files", "--stage"]
        ],
        do: Repository.git(folder, arguments)
  end

  test "the commit is the last one in common, or exactly the named one", %{tmp_dir: folder} do
    commits = [
      {"work", nil, source(1)},
      {"main", 1, source(2)},
      {"work", 1, source(3)},
      {"alone", nil, source(4)}
    ]

    Repository.create(folder, commits)
    number = fn revision -> Repository.git(folder, ["rev-parse", revision]) end

    assert Revision.commit(folder, "main", false) == {:ok, number.("work~1")}
    assert Revision.commit(folder, "main", true) == {:ok, number.("main")}
    assert Revision.commit(folder, "HEAD", false) == {:ok, number.("work")}
    assert {:error, {:git, message}} = Revision.commit(folder, "alone", false)
    assert message =~ "no commit in common"

    for name <- ["nowhere", "--output=/tmp/x", "HEAD; echo", ""] do
      assert {:error, {:git, message}} = Revision.commit(folder, name, false)
      assert message =~ "does not know"
    end
  end

  test "an earlier version is compiled once, and Git notices nothing", %{tmp_dir: folder} do
    Repository.create(folder, [{"main", nil, source(1)}, {"main", 1, source(2)}])
    File.write!(Path.join(folder, "lib/shop.ex"), source(3)["lib/shop.ex"])
    File.write!(Path.join(folder, "lib/new.ex"), "defmodule New do\nend\n")
    before = state(folder)
    project = Repository.project(folder)
    {:ok, commit} = Revision.commit(folder, "HEAD~1", false)

    assert {:ok, binaries} = Revision.beams(project, commit)
    assert value(binaries) == 1
    assert state(folder) == before
    assert File.read!(Path.join(folder, "lib/shop.ex")) =~ "3"
    refute Code.ensure_loaded?(Shop)

    # Only the finished version is left, and it is used again.
    against = Path.join(folder, "_build/sequent/against")
    assert [kept] = File.ls!(against)
    marker = Path.join([against, kept, "Elixir.Shop.beam"])
    File.write!(marker, "used again")
    assert Revision.beams(project, commit) == {:ok, ["used again"]}
  end

  test "the code is stored as if it had been compiled in place", %{tmp_dir: folder} do
    body = "{__DIR__, String.to_charlist(__ENV__.file), \"in \#{__DIR__}!\"}"

    source =
      source("@paths")["lib/shop.ex"]
      |> String.replace("def value", "@paths #{body}\n  def value")

    Repository.create(folder, [{"main", nil, %{"lib/shop.ex" => source}}])
    {:ok, commit} = Revision.commit(folder, "HEAD", false)
    {:ok, binaries} = Revision.beams(Repository.project(folder), commit)

    lib = Path.join(folder, "lib")
    assert {:{}, _, [^lib, file, text]} = value(binaries)
    assert file == String.to_charlist(Path.join(lib, "shop.ex"))
    assert text == "in #{lib}!"
  end

  # The VM orders the atoms in a map by when it first saw them. Here that is the only thing that the edit changes for `code/1`.
  test "SQ13-R31 code that is made from a map does not look edited because of another edit", %{
    tmp_dir: folder
  } do
    shop = fn first ->
      """
      defmodule Shop do
        def first, do: #{first}

        for {kind, code} <- %{Kind.Date => 5, kind_pear: 1, kind_fig: 2, kind_plum: 3, "kind of nut": 4} do
          def code(unquote(kind)), do: unquote(code)
        end
      end
      """
    end

    firsts = [
      "[:kind_pear, :kind_fig, :kind_plum, :\"kind of nut\", Kind.Date]",
      "[Kind.Date, :\"kind of nut\", :kind_plum, :kind_fig, :kind_pear]"
    ]

    [old, new] = for first <- firsts, do: %{"lib/shop.ex" => shop.(first)}
    Repository.create(folder, [{"main", nil, old}, {"main", 1, new}])

    [new, old] =
      for revision <- ["HEAD", "HEAD~1"] do
        {:ok, commit} = Revision.commit(folder, revision, false)
        {:ok, binaries} = Revision.beams(Repository.project(folder), commit)
        binaries
      end

    assert Changes.list(Program.new(new: new, old: old)).edited == [{Shop, :first, 0}]
  end

  test "five versions are kept, and nothing else in the folder is touched", %{tmp_dir: folder} do
    Repository.create(folder, [{"main", nil, source(1)}])
    against = Path.join(folder, "_build/sequent/against")
    commit = fn number -> String.duplicate("#{number}", 40) end

    for number <- 1..6 do
      path = Path.join(against, "#{commit.(number)}-1.18.0-27-dev")
      File.mkdir_p!(path)
      File.touch!(path, 1_700_000_000 + number)
    end

    for {name, age} <- [
          {"work-1-1", 7200},
          {"work-0a4f", 7200},
          {"work-2-1", 10},
          {"notes", 90_000}
        ] do
      File.mkdir_p!(Path.join(against, name))
      File.touch!(Path.join(against, name), System.os_time(:second) - age)
    end

    {:ok, head} = Revision.commit(folder, "HEAD", false)
    assert {:ok, [_]} = Revision.beams(Repository.project(folder), head)

    left = against |> File.ls!() |> Enum.sort()
    old = for number <- 3..6, do: "#{commit.(number)}-1.18.0-27-dev"
    [new] = Enum.filter(left, &String.starts_with?(&1, head))
    assert left == Enum.sort([new, "notes", "work-2-1" | old])
  end

  test "changed packages are named, and can be accepted", %{tmp_dir: folder} do
    lock = fn version ->
      ~s|%{\n  "money": {:hex, :money, "#{version}", "abc", [:mix], [], "hexpm", "def"},\n  "same": {:hex, :same, "1.0.0"},\n}\n|
    end

    first = Map.put(source(1), "mix.lock", lock.("1.0.0"))
    Repository.create(folder, [{"main", nil, first}])
    {:ok, commit} = Revision.commit(folder, "HEAD", false)
    project = Repository.project(folder)

    File.write!(project.lockfile, lock.("1.1.0"))
    assert Revision.beams(project, commit) == {:error, {:deps_changed, ["money"]}}
    assert {:ok, [_]} = Revision.beams(project, commit, current_packages: true)

    # The same content in another layout is no change.
    File.write!(project.lockfile, String.replace(lock.("1.0.0"), ", ", ",\n   "))
    assert {:ok, [_]} = Revision.beams(project, commit)
  end

  test "a changed package in the same repository is named", %{tmp_dir: folder} do
    Repository.create(folder, [
      {"main", nil, Map.put(source(1), "tax/lib/tax.ex", "defmodule Tax do\nend\n")}
    ])

    {:ok, commit} = Revision.commit(folder, "HEAD", false)
    elsewhere = System.tmp_dir!()

    project = %{
      Repository.project(folder)
      | local: %{tax: Path.join(folder, "tax"), other: elsewhere}
    }

    assert {:ok, [_]} = Revision.beams(project, commit)
    File.write!(Path.join(folder, "tax/lib/more.ex"), "defmodule More do\nend\n")
    assert Revision.beams(project, commit) == {:error, {:local_changed, [:tax]}}
  end

  test "a version that does not compile, or lacks the project, says so", %{tmp_dir: folder} do
    broken = %{"lib/shop.ex" => "defmodule Shop do\n  def value, do: missing()\nend\n"}
    Repository.create(folder, [{"main", nil, broken}])
    {:ok, commit} = Revision.commit(folder, "HEAD", false)

    assert {:error, {:compile, output}} = Revision.beams(Repository.project(folder), commit)
    assert output =~ "undefined function missing/0"
    assert File.ls!(Path.join(folder, "_build/sequent/against")) == []

    later = Path.join(folder, "later")
    File.mkdir_p!(later)
    assert {:error, {:compile, _}} = Revision.beams(Repository.project(later), commit)
  end
end
