defmodule Sequent.ReleaseReview do
  @moduledoc """
  Checks the comparative results recorded by the independent reviewer.

  The two entries for each case refer to its true and false versions. Keep
  their positions when comparing coverage. One new success must never hide
  another case that stopped working.
  """

  @review_file "bench/release-review.json"

  @doc "Stops the release when the reviewed code or comparison fails the criteria in SQ.12."
  @spec check!() :: :ok
  def check! do
    source = source!()

    with {:ok, bytes} <- File.read(@review_file),
         {:ok, %{"source" => ^source} = review} <- JSON.decode(bytes) do
      compare!(review)
    else
      _ ->
        Mix.raise("""
        Release blocked. No current comparative review in #{@review_file}.
        Source: #{source}
        See CONTRIBUTING.md and the release comparison in SQ.12.
        """)
    end
  end

  defp source! do
    files = ~w(lib priv/cpc config mix.lock)
    {changes, 0} = System.cmd("git", ~w(status --porcelain -- mix.exs) ++ files)
    if changes != "", do: Mix.raise("Commit the candidate before reviewing it.")

    {tree, 0} = System.cmd("git", ~w(ls-tree HEAD --) ++ files)
    {project, 0} = System.cmd("git", ~w(show HEAD:mix.exs))

    # The release commit changes this one value between review and publication.
    normalized =
      String.replace(
        project,
        ~r/^  @version "\d+\.\d+\.\d+(?:-dev(?:\.[1-9]\d*)?)?"$/m,
        "  @version",
        global: false
      )

    Base.encode16(:crypto.hash(:sha256, [tree, 0, normalized]), case: :lower)
  end

  defp compare!(%{
         "reviewer" => reviewer,
         "report" => report,
         "versions" => %{"sequent" => _, "lynx" => _} = versions,
         "repeatable" => true,
         "incorrect" => 0,
         "cases" => cases
       })
       when is_list(cases) and length(cases) >= 20 do
    tools = Map.keys(versions)

    unless named?(reviewer) and report?(report) and Enum.all?(Map.values(versions), &named?/1),
      do: Mix.raise("The comparison needs a reviewer, a research note and tool versions.")

    fields = Enum.sort(["id" | tools])
    ids = Enum.map(cases, &case_id!(&1, fields))

    if Enum.uniq(ids) != ids, do: Mix.raise("Each reviewed case needs a distinct ID.")

    own = results!(cases, "sequent")

    for tool <- tools -- ["sequent"] do
      other = results!(cases, tool)

      if not MapSet.subset?(other.solved, own.solved),
        do: Mix.raise("Lost answers against #{tool}.")

      if own.solved == other.solved and own.manual >= other.manual,
        do: Mix.raise("No demonstrated advantage over #{tool}.")
    end

    Mix.shell().info("Reviewed #{length(ids)} pairs. See docs/research/#{report}.")
    :ok
  end

  defp compare!(_),
    do: Mix.raise("Need at least 20 repeatable pairs against Lynx with zero incorrect answers.")

  defp named?(text), do: is_binary(text) and String.trim(text) != ""

  defp report?(name) do
    with true <- is_binary(name) and Regex.match?(~r/\AR\.\d+-[a-z0-9-]+\.md\z/, name),
         path = Path.join("docs/research", name),
         true <- File.regular?(path),
         {:ok, text} <- File.read(path) do
      named?(text)
    else
      _ -> false
    end
  end

  defp case_id!(%{"id" => id} = row, fields) do
    unless named?(id), do: Mix.raise("Missing comparison case ID.")

    if Enum.sort(Map.keys(row)) != fields,
      do: Mix.raise("Case #{id} must include exactly the tools listed in versions.")

    String.trim(id)
  end

  defp case_id!(_, _), do: Mix.raise("Missing comparison case ID.")

  defp results!(cases, tool) do
    answers = Enum.flat_map(cases, &pair!(&1, tool))

    solved =
      for {answer, i} <- Enum.with_index(answers), answer != "open", into: MapSet.new(), do: i

    %{solved: solved, manual: Enum.count(answers, &(&1 == "manual"))}
  end

  defp pair!(row, tool) do
    case row[tool] do
      [positive, negative] = pair
      when positive in ["proved", "manual", "open"] and
             negative in ["refuted", "open"] ->
        pair

      _ ->
        Mix.raise("Invalid results for #{tool} in #{row["id"]}.")
    end
  end
end

Sequent.ReleaseReview.check!()
