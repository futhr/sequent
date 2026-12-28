defmodule Sequent.LivebooksTest do
  @moduledoc "Runs the published notebook cells in order, outside the Mix test project."
  use ExUnit.Case, async: true

  @lessons [
    {"first-sweep", "[:proved, :refuted, :proved, :proved]"},
    {"discount-contract", "{:refuted, :proved}"},
    {"split-cents", "{:refuted, :proved}"},
    {"empty-range", "{:unknown, :empty_requires, :proved}"},
    {"inside-a-proof", "[:proved, :open]"},
    {"agent-decisions", "{:refuted, :proved, :refuted, :proved}"},
    {"custom-tactics", "[:unknown, :proved]"}
  ]

  test "SQ09-R30 every lesson is linked, packaged and listed in reading order" do
    paths = for {lesson, _} <- @lessons, do: "notebooks/#{lesson}.livemd"
    assert Path.wildcard("notebooks/*.livemd") == Enum.sort(paths)
    config = Mix.Project.config()
    assert "notebooks" in config[:package][:files]
    docs = config[:docs].()
    assert Enum.filter(docs[:extras], &(&1 in paths)) == paths
    assert Enum.all?(paths, &Regex.match?(docs[:groups_for_extras][:Livebooks], &1))

    readme = File.read!("README.md")

    for path <- paths do
      assert readme =~ "(#{path})"
      assert File.read!(path) =~ ~s(version = "#{config[:version]}")
    end
  end

  @tag :tmp_dir
  test "SQ09-R29 a copy outside the checkout explains how to locate Sequent", %{tmp_dir: dir} do
    {output, status} = run("first-sweep", dir, dir)
    assert status != 0
    assert output =~ "Set SEQUENT_PATH"
  end

  @tag :engine
  @tag :tmp_dir
  test "SQ09-R29 SQ09-R30 the examples produce their published answers", %{tmp_dir: dir} do
    for {lesson, answer} <- @lessons do
      path = if lesson == "first-sweep", do: nil, else: File.cwd!()
      {output, status} = run(lesson, dir, path)
      assert status == 0, "#{lesson} failed\n#{output}"
      assert String.ends_with?(String.trim_trailing(output), answer), "#{lesson}\n#{output}"
    end

    {output, status} = run("first-sweep", dir, nil, [{"SEQUENT_CVC5", Path.join(dir, "absent")}])
    assert status != 0
    assert output =~ "mix sequent.setup"
    refute output =~ "GiftCard.balance"
  end

  defp run(lesson, dir, checkout, overrides \\ []) do
    System.cmd(
      "elixir",
      ["--erl", "+S 2:2", "test/fixtures/livebooks/run.exs", "notebooks/#{lesson}.livemd"],
      env:
        overrides ++
          [
            {"SEQUENT_PATH", checkout},
            {"MIX_INSTALL_DIR", dir},
            {"MIX_BUILD_PATH", nil},
            {"MIX_DEPS_PATH", nil},
            {"MIX_ENV", nil}
          ],
      stderr_to_stdout: true
    )
  end
end
