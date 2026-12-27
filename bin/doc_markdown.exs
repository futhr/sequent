defmodule Sequent.DocMarkdown do
  @moduledoc "Renders spec metadata and resolves links to the three README pages in HexDocs."
  @behaviour ExDoc.Markdown

  alias ExDoc.Markdown.Earmark

  @impl true
  def available?, do: Earmark.available?()

  @impl true
  def to_ast(text, options) do
    ast = Earmark.to_ast(page(text), options)

    if options[:file] && text =~ "README.md" do
      ExDoc.DocAST.map_tags(ast, fn
        {:a, attrs, body, meta} ->
          {:a, Keyword.update!(attrs, :href, &index_link(&1, options[:file])), body, meta}

        node ->
          node
      end)
    else
      ast
    end
  end

  # ExDoc resolves extras by basename, so all three README links would otherwise
  # lead to the last index in the list of extras.
  @indexes %{
    "README.md" => "readme.html",
    "docs/specs/README.md" => "specs.html",
    "docs/research/README.md" => "research-notes.html"
  }

  defp index_link(href, file) do
    with %URI{scheme: nil, host: nil, path: path} = uri when is_binary(path) <- URI.parse(href),
         "README.md" <- Path.basename(path),
         source = path |> Path.expand(Path.dirname(file)) |> Path.relative_to_cwd(),
         {:ok, page} <- Map.fetch(@indexes, source) do
      URI.to_string(%{uri | path: page})
    else
      _ -> href
    end
  end

  defp page("---\nsequent:\n" <> rest) do
    [metadata, body] = String.split(rest, "\n---\n", parts: 2)
    [title, content] = body |> String.trim_leading() |> String.split("\n", parts: 2)
    [_, status] = Regex.run(~r/^  status: (\w+)$/m, metadata)
    [_, date] = Regex.run(~r/^  updated: "(\d{4}-\d{2}-\d{2})"$/m, metadata)
    "#{title}\n\n*#{String.capitalize(status)} · Updated #{date}*\n#{content}"
  end

  defp page(text), do: text
end
