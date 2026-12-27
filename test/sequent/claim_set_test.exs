defmodule Sequent.ClaimSetTest do
  use ExUnit.Case, async: true

  alias Sequent.Answer
  alias Sequent.ClaimSet
  alias Sequent.Command
  alias Sequent.Command.Options
  alias Sequent.Index
  alias Sequent.Settings

  @answer %Answer{claim: {:law, {PrintDesk, :approved, 1}}, verdict: :proved}

  test "SQ09-R33 SQ09-R35 an unpinned review keeps the original digest format" do
    # Neither reference module has any specs or contracts.
    bytes = :erlang.term_to_binary({:sequent_claims_v1, [], [@answer.claim]}, [:deterministic])
    expected = Base.encode16(:crypto.hash(:sha256, bytes), case: :lower)
    assert ClaimSet.digest(reference(), [@answer]) == expected
  end

  test "SQ09-R34 a missing review, a match and an empty check have distinct results" do
    digest = ClaimSet.digest(reference(), [@answer])
    assert ClaimSet.matches?(digest, nil) == nil
    assert ClaimSet.matches?(digest, digest)
    refute ClaimSet.matches?(nil, digest)
    assert ClaimSet.message(digest, true) == []
    assert ClaimSet.message(digest, nil) == []
    assert ClaimSet.message(nil, false) =~ "No claims"
    assert IO.iodata_to_binary(ClaimSet.message(digest, false)) =~ digest
  end

  test "an allowance must name a verdict for this check and can only appear once" do
    assert {:ok, _, []} = Command.parse(~w(--allow unknown --allow proved_if))
    assert {:ok, _, []} = Command.parse(~w(--against main --allow open))
    assert {:error, _} = Command.parse(~w(--allow open))
    assert {:error, _} = Command.parse(~w(--against main --allow unknown))
    assert {:error, _} = Command.parse(~w(--allow unknown --allow unknown))
  end

  test "SQ09-R34 a second expectation cannot replace the reviewed digest" do
    first = String.duplicate("a", 64)

    for other <- [first, String.duplicate("b", 64)] do
      assert {:error, message} =
               Command.parse(["--expect-claims", first, "--expect-claims=#{other}"])

      assert message =~ "--expect-claims"
    end
  end

  test "SQ09-R36 pinning needs a strict contract check that records or verifies a digest" do
    pin = ~w(--pin-module Rules.Original)
    assert {:error, _} = Command.parse(pin)
    assert {:ok, _, []} = Command.parse(pin ++ ["--expect-claims", String.duplicate("c", 64)])

    for other <- [
          ~w(--sweep),
          ~w(--against main),
          ~w(--allow unknown),
          ~w(--explain X),
          ~w(--watch)
        ] do
      assert {:error, _} = Command.parse(pin ++ ~w(--format json) ++ other)
    end
  end

  test "SQ09-R36 neither side of a review may weaken the project settings" do
    assert :checked = Options.build([])
    assert :force = Options.build(fresh: true)

    for options <- [[pin_module: "Rules.Original"], [expect_claims: String.duplicate("a", 64)]] do
      assert :force = Options.build(options)
      assert :ok = Options.validate_settings(options, %Settings{})

      for source <- [
            "[allow: [:unknown]]",
            ~s([accept: [{Rules, :check, 1, :ensures, "needs review"}]]),
            "[models: [{&Rules.check/1, &Model.check/1}]]"
          ] do
        assert {:ok, settings} = Settings.parse(source)
        assert :ok = Options.validate_settings([], settings)
        assert {:error, _} = Options.validate_settings(options, settings)
      end
    end
  end

  test "SQ09-R35 pins bind private helpers, exports and module names but ignore positions" do
    original = reference()
    names = ~w(Rules.Original Rules.Other)
    digest = digest(original, names)
    assert digest == digest(original, ~w(Rules.Other Rules.Original Rules.Other))
    assert digest == digest(reference(prefix: "\n\n"), names)
    refute digest == digest(original, ["Rules.Original"])
    refute digest == digest(reference(limit: 11), names)
    refute digest == digest(reference(visibility: "def"), names)
    assert digest(original, []) == digest(reference(limit: 11), [])
    assert digest(original, []) == ClaimSet.digest(original, [@answer])
    assert ClaimSet.digest(original, []) == nil
  end

  test "SQ09-R35 only readable project modules can be pinned" do
    index = reference()
    assert {:error, _} = ClaimSet.pin(index, ["Rules"])
    assert {:error, _} = ClaimSet.pin(index, ["Enum"])
    unreadable = put_in(index.modules[Rules.Original].problem, :no_debug_info)
    assert {:error, message} = ClaimSet.pin(unreadable, ["Rules.Original"])
    assert message =~ "Rules.Original"
  end

  defp digest(index, names) do
    {:ok, pins} = ClaimSet.pin(index, names)
    ClaimSet.digest(index, [@answer], pins)
  end

  defp reference(options \\ []) do
    source = """
    #{options[:prefix]}
    defmodule Rules.Original do
      @compile :debug_info
      def allow?(copies), do: copies <= limit()
      #{options[:visibility] || "defp"} limit(), do: #{options[:limit] || 10}
    end

    defmodule Rules.Other do
      @compile :debug_info
    end
    """

    beams =
      for {name, beam} <- Code.compile_string(source) do
        :code.delete(name)
        :code.purge(name)
        beam
      end

    Index.new(beams, [], nil)
  end
end
