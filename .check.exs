[
  parallel: false,
  skipped: false,
  tools: [
    {:compiler, command: "mix compile --warnings-as-errors --force"},
    {:formatter, command: "mix format --check-formatted"},
    {:credo, command: "mix credo --strict"},
    {:mix_audit, command: "mix deps.audit"},
    {:hex_audit, command: "mix hex.audit"},
    {:unused_deps, command: "mix deps.unlock --check-unused"},
    {:doctor, command: "mix doctor"},
    {:docs_check, command: "elixir bin/check-docs.exs"},
    {:ex_doc, command: "mix docs --warnings-as-errors"},
    {:ex_unit, command: "mix test.cover"},
    # The test build includes functions with deliberately false typespecs.
    {:dialyzer, command: "mix dialyzer", env: %{"MIX_ENV" => "dev"}}
  ]
]
