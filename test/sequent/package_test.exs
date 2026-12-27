defmodule Sequent.PackageTest do
  @moduledoc "What a project gets when it adds Sequent: no other package, no process, and files that belong there."
  use ExUnit.Case, async: true

  test "it brings no other package and starts nothing" do
    config = Mix.Project.config()

    for {name, _, options} <- config[:deps] do
      assert {name, [:dev, :test], false} == {name, options[:only], options[:runtime]}
    end

    assert Application.spec(:sequent, :mod) == []
    assert Application.spec(:sequent, :registered) == []

    # Everything that it needs comes with Elixir and Erlang/OTP.
    own = [:kernel, :stdlib, :elixir, :mix, :crypto, :inets, :ssl, :public_key]
    assert Application.spec(:sequent, :applications) -- own == []
  end

  test "it has the code, the rules of the checker and the guides, and nothing private" do
    patterns = Mix.Project.config()[:package][:files]
    files = for pattern <- patterns, file <- Path.wildcard(pattern, match_dot: true), do: file
    assert length(files) == length(patterns)

    for needed <- ~w[lib priv/cpc guides README.md LICENSE NOTICE CHANGELOG.md mix.exs],
        do: assert(needed in files)

    for private <- ~w[test bench docs .github .agents], do: refute(private in files)
    # cvc5 has its own licence, and it goes along with the rules.
    assert Path.wildcard("priv/cpc/**/{COPYING,LICENSE}*") != []
  end
end
