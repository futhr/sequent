defmodule Sequent.SurroundingsTest do
  @moduledoc "The command in other places than a tidy project: an umbrella, a folder of a larger repository, a run that is cut off."
  use ExUnit.Case, async: true

  alias Sequent.Test.Repository

  @moduletag :engine
  @moduletag :tmp_dir
  @moduletag timeout: 300_000

  defp mix(folder, arguments, more \\ []) do
    System.cmd("mix", ["sequent" | arguments],
      cd: folder,
      stderr_to_stdout: true,
      env: environment(more)
    )
  end

  defp environment(more) do
    libraries = :code.lib_dir(:sequent) |> to_string() |> Path.dirname()

    [
      {"ERL_LIBS", libraries},
      {"MIX_ENV", "dev"},
      {"MIX_BUILD_PATH", nil},
      {"MIX_DEPS_PATH", nil} | more
    ]
  end

  defp objects(output),
    do: for("{" <> _ = line <- String.split(output, "\n"), do: JSON.decode!(line))

  defp project(app, more \\ "") do
    """
    defmodule #{Macro.camelize(app)}.MixProject do
      use Mix.Project

      def project,
        do: [app: :#{app}, version: "1.0.0", elixir: "~> 1.18", deps: [], prune_code_paths: false#{more}]

      def application, do: []
    end
    """
  end

  @tax """
  defmodule Tax do
    @spec of(integer()) :: integer()
    def of(amount), do: div(amount, 5)
  end
  """

  @till """
  defmodule Till do
    use Sequent, check: :contracts

    @ensures result == amount + div(amount, 5)
    @spec total(integer()) :: integer()
    def total(amount), do: amount + Tax.of(amount)
  end
  """

  @tag :soundness
  test "SQ08-R8 a same-size edit with an unchanged timestamp must reach the prover", %{
    tmp_dir: folder
  } do
    files = %{"lib/tax.ex" => @tax, "lib/till.ex" => @till}
    Repository.create(folder, [{"main", nil, files}])
    path = Path.join(folder, "lib/tax.ex")
    stamp = System.os_time(:second) - 60

    write = fn divisor ->
      File.write!(path, String.replace(@tax, "div(amount, 5)", "div(amount, #{divisor})"))
      File.touch!(path, stamp)
    end

    # Till.total(5) must return 6. With a divisor of 6 it returns 5.
    write.(5)
    assert {_, 0} = mix(folder, [])
    assert {output, 0} = mix(folder, [])
    refute output =~ "Compiling"

    for command <- [~w(do compile + sequent --fresh), ~w(sequent --fresh), ~w(sequent)] do
      check = fn ->
        System.cmd("mix", command ++ ~w(--format json),
          cd: folder,
          stderr_to_stdout: true,
          env: environment([])
        )
      end

      write.(6)
      assert {output, 1} = check.()
      assert [%{"verdict" => "refuted"}, %{"exit_code" => 1}] = objects(output)
      write.(5)
      assert {output, 0} = check.()
      assert [%{"verdict" => "proved"}, %{"exit_code" => 0}] = objects(output)
    end

    write.(6)
    before = Repository.git(folder, ~w(status --porcelain))
    assert {output, 1} = mix(folder, ~w(--against HEAD --format json))

    assert %{"function" => "Tax.of/1", "claim" => "same", "verdict" => "refuted"} =
             hd(objects(output))

    assert Repository.git(folder, ~w(status --porcelain)) == before
  end

  test "an umbrella is checked once, for all of its applications together", %{tmp_dir: folder} do
    apps =
      ", build_path: \"../../_build\", deps_path: \"../../deps\", lockfile: \"../../mix.lock\""

    umbrella =
      String.replace(
        project("shops"),
        "app: :shops, version: \"1.0.0\", elixir: \"~> 1.18\"",
        "apps_path: \"apps\""
      )

    files = %{
      "mix.exs" => umbrella,
      "apps/tax/mix.exs" => project("tax", apps),
      "apps/tax/lib/tax.ex" => @tax,
      "apps/till/mix.exs" => project("till", apps),
      "apps/till/lib/till.ex" => @till
    }

    Repository.create(folder, [{"main", nil, files}])

    # The claim needs the code of the other application.
    assert {output, 0} = mix(folder, ["--all"])
    assert output =~ ~r/^proved +Till.total\/1/m
    # Once, and not once for each application.
    assert [_] = Regex.scan(~r/^proved/m, output)

    # An edit in one of them matters for a function in the other.
    tax = Path.join(folder, "apps/tax/lib/tax.ex")
    File.write!(tax, String.replace(@tax, "div(amount, 5)", "div(amount, 4)"))
    File.touch!(tax, System.os_time(:second) + 5)
    assert {output, 1} = mix(folder, ["--format", "json"])

    assert [%{"function" => "Till.total/1", "verdict" => "refuted"}, %{"claim" => "run"}] =
             objects(output)

    assert {output, 1} = mix(folder, ["--against", "HEAD", "--format", "json"])

    assert %{"function" => "Tax.of/1", "claim" => "same", "verdict" => "refuted"} =
             hd(objects(output))
  end

  test "a project can lie in a folder of a larger repository", %{tmp_dir: folder} do
    files = %{
      "readme.txt" => "Everything is in one place.",
      "services/till/mix.exs" => project("till"),
      "services/till/lib/tax.ex" => @tax,
      "services/till/lib/till.ex" => @till,
      "services/till/.gitignore" => "/_build\n"
    }

    Repository.create(folder, [{"main", nil, files}])
    inside = Path.join(folder, "services/till")
    assert {_, 0} = mix(inside, [])

    tax = Path.join(inside, "lib/tax.ex")
    File.write!(tax, String.replace(@tax, "div(amount, 5)", "Integer.floor_div(amount, 5)"))
    File.touch!(tax, System.os_time(:second) + 5)
    before = Repository.git(folder, ["status", "--porcelain"])
    assert {output, 1} = mix(inside, ["--against", "HEAD", "--format", "json"])

    assert %{
             "function" => "Tax.of/1",
             "claim" => "same",
             "verdict" => "refuted",
             "file" => "lib/tax.ex"
           } =
             hd(objects(output))

    assert Repository.git(folder, ["status", "--porcelain"]) == before
    # One folder up there is no project.
    assert {output, 3} = mix(Path.dirname(inside), [])
    assert output =~ "There is no mix.exs in this folder"
  end

  test "without the solver nothing is claimed, whatever was found before", %{tmp_dir: folder} do
    Repository.create(folder, [{"main", nil, %{"lib/tax.ex" => @tax, "lib/till.ex" => @till}}])
    empty = Path.join(folder, "_build/nothing")
    File.mkdir_p!(empty)
    without = [{"SEQUENT_CACHE", empty}, {"SEQUENT_CVC5", nil}, {"SEQUENT_ETHOS", nil}]

    assert {_, 0} = mix(folder, [])

    for arguments <- [[], ["--fresh"], ["--sweep"], ["--against", "HEAD"]] do
      assert {output, 3} = mix(folder, arguments, without)
      assert output =~ "is not installed. Run `mix sequent.setup` once"
      refute output =~ "proved"
    end

    assert {output, 3} = mix(folder, ["--format", "json"], without)
    assert %{"claim" => "run", "exit_code" => 3} = output |> objects() |> List.last()
  end

  test "a comparison that is cut off leaves Git alone, and the next one works", %{tmp_dir: folder} do
    # Compiling the earlier version takes long enough to be interrupted in the middle.
    slow =
      String.replace(
        @tax,
        "defmodule Tax do\n",
        "defmodule Tax do\n  if File.exists?(\"/tmp\"), do: Process.sleep(3_000)\n"
      )

    Repository.create(folder, [
      {"main", nil, %{"lib/tax.ex" => slow}},
      {"main", 1,
       %{
         "lib/tax.ex" =>
           String.replace(@tax, "div(amount, 5)", "if(amount == 0, do: 0, else: div(amount, 5))")
       }}
    ])

    {_, 0} = mix(folder, [])

    state = fn ->
      for arguments <- [["status", "--porcelain"], ["worktree", "list"], ["stash", "list"]],
          do: Repository.git(folder, arguments)
    end

    before = state.()

    port =
      Port.open({:spawn_executable, System.find_executable("mix")}, [
        :binary,
        :exit_status,
        :stderr_to_stdout,
        args: ["sequent", "--against", "HEAD~1"],
        cd: folder,
        env:
          for(
            {name, value} <- environment([]),
            do: {to_charlist(name), if(value, do: to_charlist(value), else: false)}
          )
      ])

    {:os_pid, pid} = Port.info(port, :os_pid)
    work = Path.join(folder, "_build/sequent/against")
    assert soon(fn -> match?({:ok, [_ | _]}, File.ls(work)) end)
    # The launcher becomes the VM, so this is the process that Ctrl-C would end.
    System.cmd("/bin/sh", ["-c", "kill -TERM $1", "sh", "#{pid}"])
    assert_receive {^port, {:exit_status, _}}, 30_000

    assert state.() == before
    assert {output, 0} = mix(folder, ["--against", "HEAD~1"])
    assert output =~ "1 function edited: 1 same"
    assert state.() == before
  end

  defp soon(check, tries \\ 400) do
    cond do
      check.() -> true
      tries == 0 -> false
      true -> Process.sleep(50) && soon(check, tries - 1)
    end
  end

  test "a terminal gets the same words in colour", %{tmp_dir: folder} do
    Repository.create(folder, [{"main", nil, %{"lib/tax.ex" => @tax, "lib/till.ex" => @till}}])
    {plain, 0} = mix(folder, ["--all"])
    refute plain =~ "\e["

    # `script` runs a command as if in a terminal. It takes the command in another form on each system.
    command = "mix sequent --all"

    arguments =
      if match?({:unix, :darwin}, :os.type()),
        do: ["-q", "/dev/null", "sh", "-c", command],
        else: ["-qec", command, "/dev/null"]

    if script = System.find_executable("script") do
      {coloured, 0} =
        System.cmd(script, arguments,
          cd: folder,
          stderr_to_stdout: true,
          env: environment([{"TERM", "xterm"}])
        )

      words = coloured |> String.replace(~r/\e\[[0-9;]*[mK]/, "") |> String.replace("\r", "")
      report = plain |> String.split("\n") |> Enum.filter(&(&1 =~ ~r/^proved/))
      assert report != []
      for line <- report, do: assert(words =~ line)
    end
  end
end
