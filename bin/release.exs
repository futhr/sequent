defmodule Sequent.Release do
  @moduledoc """
  Prepares a local version commit and tag. Numbered previews and the first
  stable release date the hand-written notes. GitOps handles later releases.
  """

  alias GitOps.Config

  @switches [
    dev: :boolean,
    dry_run: :boolean,
    yes: :boolean,
    initial: :boolean,
    no_major: :boolean,
    force_patch: :boolean
  ]

  @doc "Previews the release or asks before changing the checkout."
  @spec run([String.t()]) :: :ok
  def run(args) do
    {opts, rest} = OptionParser.parse!(args, strict: @switches)
    if rest != [], do: Mix.raise("Unexpected arguments to mix release: #{Enum.join(rest, " ")}")

    unless opts[:dry_run] || git(~w(status --porcelain)) == "" do
      Mix.raise("Start a release from a clean checkout. Review git status first.")
    end

    if opts[:dry_run], do: Mix.shell().info("Preview only.")
    unless opts[:dry_run] || opts[:dev], do: Mix.Task.run("release.review")

    version = Mix.Project.config()[:version]
    tags = git(~w(tag --merged HEAD --list v[0-9]*)) |> String.split()

    if String.contains?(version, "-dev") do
      prepare_preview_or_first_stable(version, tags, opts)
    else
      later_release(version, tags, opts, args)
    end
  end

  defp later_release(version, tags, opts, args) do
    cond do
      opts[:dev] ->
        Mix.raise("Only a development version can use --dev.")

      opts[:initial] ->
        Mix.raise("Only the first release can use --initial.")

      (Config.prefix() <> version) not in tags ->
        Mix.raise("The tag for #{version} is missing. Check the local history and version tags.")

      opts[:dry_run] ->
        Mix.Task.run("git_ops.release", args)

      confirm?(opts) ->
        Mix.Task.run("git_ops.release", ["--yes" | args])

      true ->
        :ok
    end
  end

  defp prepare_preview_or_first_stable(current, tags, opts) do
    if opts[:force_patch] || opts[:no_major],
      do: Mix.raise("The first version comes from mix.exs.")

    base = hd(String.split(current, "-", parts: 2))
    number = next_number!(current, tags)
    version = if opts[:dev], do: "#{base}-dev.#{number}", else: base
    tag = Config.prefix() <> version
    if git(["tag", "--list", tag]) != "", do: Mix.raise("Tag #{tag} already exists.")

    heading = "## [#{tag}](#{Config.repository_url()}/tree/#{tag}) (#{Date.utc_today()})"
    notes = if opts[:dev], do: "## Unreleased\n\n" <> heading, else: heading

    notebooks =
      for {path, :raw} <- Application.fetch_env!(:git_ops, :managed_files) do
        {path, replace(path, current, version)}
      end

    files =
      [
        {"mix.exs", replace("mix.exs", ~s(@version "#{current}"), ~s(@version "#{version}"))},
        {"CHANGELOG.md", replace("CHANGELOG.md", "## Unreleased\n", notes <> "\n")}
      ] ++ installation_files(current, version, base, opts) ++ notebooks

    Mix.shell().info("Release #{tag} will keep the existing notes and pin the Livebooks.")
    for {path, _} <- files, do: Mix.shell().info("  #{path}")

    if !opts[:dry_run] && confirm?(opts) do
      for {path, contents} <- files, do: File.write!(path, contents)
      git(["commit", "-m", "chore: release version #{tag}", "--" | Enum.map(files, &elem(&1, 0))])
      git(["tag", "-a", tag, "-m", "Release #{tag}"])
    end

    :ok
  end

  defp next_number!(current, tags) do
    case Version.parse!(current) do
      %Version{pre: ["dev"], build: nil} when tags == [] ->
        1

      %Version{pre: ["dev", n], build: nil} when is_integer(n) and n > 0 ->
        unless (Config.prefix() <> current) in tags,
          do: Mix.raise("The tag for #{current} is missing.")

        n + 1

      _ ->
        Mix.raise("Check the development version and local tag history.")
    end
  end

  defp installation_files(current, version, base, opts) do
    old = if String.ends_with?(current, "-dev"), do: "~> " <> base, else: current
    new = if opts[:dev], do: version, else: "~> " <> base
    notice = ~r/^> \*\*Pre-release\*\*.*\n(?:> .*\n)*\n/m

    for path <- Application.fetch_env!(:git_ops, :manage_readme_version),
        old != new or path == "README.md" do
      text =
        if old == new,
          do: File.read!(path),
          else: replace(path, ~s({:sequent, "#{old}"), ~s({:sequent, "#{new}"))

      if path == "README.md" && !opts[:dev] do
        {path, String.replace(text, notice, "", global: false)}
      else
        {path, text}
      end
    end
  end

  defp confirm?(opts),
    do: opts[:yes] || Mix.shell().yes?("Create a local release commit and tag?")

  defp replace(path, pattern, replacement) do
    original = File.read!(path)
    updated = String.replace(original, pattern, replacement, global: false)

    if updated == original,
      do: Mix.raise("Could not prepare #{path}. Check the first release instructions.")

    updated
  end

  defp git(args) do
    case System.cmd("git", args, stderr_to_stdout: true) do
      {output, 0} -> String.trim(output)
      {error, _} -> Mix.raise(error)
    end
  end
end

Sequent.Release.run(System.argv())
