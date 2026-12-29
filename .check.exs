# An advisory about a dependency is a warning here, so that it does not stop unrelated work. The findings are still printed.
# `mix release.check` runs both audits again, and there a finding is an error.
audit = fn task ->
  warning = "Warning: mix #{task} did not pass, see above. This does not fail the check."
  ["sh", "-c", "mix #{task} || echo '#{warning}'"]
end

[
  parallel: false,
  skipped: false,
  tools: [
    {:compiler, command: "mix compile --warnings-as-errors --force"},
    {:formatter, command: "mix format --check-formatted"},
    # Check the rules we publish. Downstream projects handle the sync.
    {:usage_rules,
     command: "mix usage_rules.validate usage-rules.md", env: %{"MIX_ENV" => "dev"}},
    {:credo, command: "mix credo --strict"},
    {:mix_audit, command: audit.("deps.audit")},
    {:hex_audit, command: audit.("hex.audit")},
    {:unused_deps, command: "mix deps.unlock --check-unused"},
    {:doctor, command: "mix doctor"},
    {:docs_check, command: "elixir bin/check-docs.exs"},
    {:ex_doc, command: "mix docs --warnings-as-errors"},
    {:ex_unit, command: "mix test.cover"},
    # The test build includes functions with deliberately false typespecs.
    {:dialyzer, command: "mix dialyzer", env: %{"MIX_ENV" => "dev"}}
  ]
]
