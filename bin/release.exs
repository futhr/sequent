defmodule Sequent.Release do
  @moduledoc """
  Prepares a local version commit and tag. GitOps needs an earlier tag for an
  existing changelog, so the first release dates the hand-written notes.
  """

  alias GitOps.Config

  @switches [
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

    if opts[:dry_run] do
      Mix.shell().info("Preview only. Run mix release.review to check the comparative evidence.")
    else
      Mix.Task.run("release.review")
    end

    version = Mix.Project.config()[:version]
    tags = git(~w(tag --merged HEAD --list v[0-9]*)) |> String.split()

    cond do
      tags == [] and String.ends_with?(version, "-dev") ->
        first_release(version, opts)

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

  defp first_release(current, opts) do
    if opts[:force_patch] || opts[:no_major],
      do: Mix.raise("The first version comes from mix.exs.")

    version = String.trim_trailing(current, "-dev")
    tag = Config.prefix() <> version
    if git(["tag", "--list", tag]) != "", do: Mix.raise("Tag #{tag} already exists.")

    heading = "## [#{tag}](#{Config.repository_url()}/releases/tag/#{tag}) (#{Date.utc_today()})"

    notebooks =
      for {path, :raw} <- Application.fetch_env!(:git_ops, :managed_files) do
        {path, replace(path, current, version)}
      end

    files = [
      {"mix.exs", replace("mix.exs", ~s(@version "#{current}"), ~s(@version "#{version}"))},
      {"README.md", replace("README.md", ~r/^> \*\*Pre-release\*\*.*\n(?:> .*\n)*\n/m, "")},
      {"CHANGELOG.md", replace("CHANGELOG.md", "## Unreleased\n", heading <> "\n")}
      | notebooks
    ]

    Mix.shell().info("First release #{tag} will keep the existing notes and pin the Livebooks.")
    for {path, _} <- files, do: Mix.shell().info("  #{path}")

    if !opts[:dry_run] && confirm?(opts) do
      for {path, contents} <- files, do: File.write!(path, contents)
      git(["commit", "-m", "chore: release version #{tag}", "--" | Enum.map(files, &elem(&1, 0))])
      git(["tag", "-a", tag, "-m", "Release #{tag}"])
    end

    :ok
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
