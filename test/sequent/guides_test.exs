defmodule Sequent.GuidesTest do
  @moduledoc """
  Checks every example in the README, guides and usage rules that says `use Sequent`.

  All of its claims have to be proved without any assumption. A comment before an example says when that is not so:
  `<!-- some of these are refuted -->`. With `<!-- needs Window -->` it is compiled together with the earlier example that defines this
  module. A block after `<!-- report -->` has to be what `mix sequent --all` really prints about
  the last example.
  """
  use ExUnit.Case, async: true

  alias Sequent.Check
  alias Sequent.Contract
  alias Sequent.Program
  alias Sequent.Report

  @moduletag :engine

  @files ["README.md", "usage-rules.md" | Path.wildcard("guides/*.md")]
  @block ~r/(?:^<!-- ([^\n]*) -->\n)?^```(elixir|text)\n(.*?)^```/ms

  setup_all do
    # Several examples have the same name. They are compiled one after the other, and only the last one stays.
    Code.put_compiler_option(:debug_info, true)
    :ok
  end

  for file <- @files do
    test "the examples in #{file}" do
      blocks =
        for [_, note, kind, text] <- Regex.scan(@block, File.read!(unquote(file))),
            do: {note, kind, text}

      blocks |> Enum.map(&with_needed(&1, blocks)) |> Enum.reduce(nil, &block/2)
    end
  end

  test "there are examples" do
    assert example?(File.read!("usage-rules.md"))

    count =
      for file <- @files,
          [_, _, "elixir", text] <- Regex.scan(@block, File.read!(file)),
          example?(text),
          do: text

    assert length(count) >= 8
  end

  test "the first page warns before anything is run" do
    [before, _] =
      "guides/getting-started.md" |> File.read!() |> String.split("## Install", parts: 2)

    assert before =~ "Checking runs your code"
    assert before =~ "random arguments"
    # An earlier version is compiled, and that runs its macros.
    assert before =~
             "`--against` also compiles an earlier version of your project. Its macros and its configuration run"
  end

  defp with_needed({"needs " <> name, kind, text}, blocks) do
    needed = for {_, _, other} <- blocks, other =~ "defmodule #{name} do", do: other
    assert [definition] = needed
    {"", kind, definition <> text}
  end

  defp with_needed(block, _), do: block

  defp example?(text), do: text =~ ~r/^defmodule .*^  use Sequent$/ms

  defp block({note, "elixir", text}, last) do
    if example?(text) do
      {program, answers} = check(text)
      verdicts = answers |> Enum.map(& &1.verdict) |> Enum.uniq()

      if note == "some of these are refuted",
        do: assert(:refuted in verdicts),
        else: assert({text, verdicts} == {text, [:proved]})

      Enum.map_join(answers, "\n", &Report.claim(program, &1))
    else
      last
    end
  end

  defp block({"report", "text", text}, last) do
    assert last != nil
    printed = lines(last)
    assert [] == for(line <- lines(text), line not in printed, do: line)
    last
  end

  defp block(_, last), do: last

  # The place depends on the name of the file, which the reader chooses.
  defp lines(text) do
    for line <- text |> IO.iodata_to_binary() |> String.split("\n", trim: true),
        do: String.replace(line, ~r"lib/\w+\.ex", "lib/example.ex")
  end

  defp check(text) do
    modules = Code.compile_string(text, "lib/example.ex")
    {names, beams} = Enum.unzip(modules)
    program = Program.new(new: beams, own: names)

    {:ok, answers} =
      Check.run(program, Enum.filter(names, &Contract.options(program, &1)), jobs: 4)

    for name <- names do
      :code.delete(name)
      :code.purge(name)
    end

    assert answers != []
    {program, answers}
  end
end
