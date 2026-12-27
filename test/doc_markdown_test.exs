Code.require_file("../bin/doc_markdown.exs", __DIR__)

defmodule Sequent.DocMarkdownTest do
  use ExUnit.Case, async: true

  alias Sequent.DocMarkdown

  test "SQ09-R31 distinguishes the three README pages when ExDoc flattens the paths" do
    for {source, link, expected} <- [
          {"guides/getting-started.md", "../README.md#try-it-in-livebook",
           "readme.html#try-it-in-livebook"},
          {"docs/tasks/sequent-tasks.md", "../specs/README.md", "specs.html"},
          {"CONTRIBUTING.md", "docs/research/README.md", "research-notes.html"},
          {"README.md", "https://example.org/README.md", "https://example.org/README.md"}
        ] do
      assert [{:p, _, [{:a, attrs, _, _}], _}] = DocMarkdown.to_ast("[go](#{link})", file: source)
      assert attrs[:href] == expected
    end
  end

  test "the title comes first and the status survives rendering" do
    for file <- Path.wildcard("docs/specs/SQ.*.md") ++ Path.wildcard("docs/research/R.*.md") do
      source = File.read!(file)
      [_, status] = Regex.run(~r/^  status: (\w+)$/m, source)
      [_, title] = Regex.run(~r/^# (.+)$/m, source)
      assert [{:h1, _, [^title], _}, {:p, _, metadata, _} | _] = DocMarkdown.to_ast(source, [])
      assert ExDoc.DocAST.text(metadata) =~ String.capitalize(status)
    end
  end

  test "ordinary Markdown passes through unchanged" do
    text = "# Example\n\n---\n\nSome text"
    assert DocMarkdown.to_ast(text, []) == ExDoc.Markdown.Earmark.to_ast(text, [])
  end
end
