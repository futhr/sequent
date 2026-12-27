import Config

if config_env() in [:dev, :test] do
  config :git_ops,
    mix_project: Mix.Project.get!(),
    repository_url: Mix.Project.config()[:source_url],
    changelog_file: "CHANGELOG.md",
    version_tag_prefix: "v",
    manage_mix_version?: true,
    manage_readme_version: ["README.md", "guides/getting-started.md"],
    managed_files: Enum.map(Path.wildcard("notebooks/*.livemd"), &{&1, :raw}),
    github_handle_lookup?: false,
    release_strategy: :commit,
    types: [bench: [hidden?: true], docs: [header: "Documentation"]]
end
