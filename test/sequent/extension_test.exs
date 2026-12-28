defmodule Sequent.ExtensionTest do
  use ExUnit.Case, async: true

  alias Sequent.Answer
  alias Sequent.ClaimSet
  alias Sequent.Extension
  alias Sequent.Index
  alias Sequent.Settings
  alias Sequent.Test.Versions

  @moduletag :soundness

  @sample """
  defmodule OfflinePack do
    use Sequent.Extension, models: [{&Distance.steps/1, &Model.steps/1}],
      decision_model: NoNetwork, proof_advisor: OfflineOrder, estimator: Counts
  end
  """

  test "SQ09-R38 SQ09-R39 resolve inert attributes without loading the extension" do
    [beam] = Versions.compile(@sample)
    refute :code.is_loaded(OfflinePack)
    assert {:ok, manifest} = Extension.read(OfflinePack, beam)
    assert manifest.models == [{{Distance, :steps, 1}, {Model, :steps, 1}}]
    assert manifest.decision_model == NoNetwork
    assert manifest.proof_advisor == OfflineOrder
    assert manifest.estimator == Counts
    refute :code.is_loaded(OfflinePack)
    refute :code.is_loaded(NoNetwork)
    assert {:error, _} = Extension.read(Other, beam)
  end

  @tag :tmp_dir
  test "settings reject code, missing extensions, duplicates and arity mismatches", %{
    tmp_dir: dir
  } do
    file = Path.join(dir, ".sequent.exs")
    File.write!(file, "[extensions: [\n  MissingPack]]")
    assert {:error, ".sequent.exs:2: " <> _} = Settings.read(dir)
    File.write!(file, "[extensions: [Enum]]")
    assert {:error, _} = Settings.read(dir)
    assert {:error, _} = Settings.parse("[extensions: [System.system_time()]]")
    assert {:error, _} = Settings.parse("[extensions: [Foo, Foo]]")
    assert {:error, _} = Settings.parse("[extensions: [:unknown]]")

    assert_raise ArgumentError, fn ->
      Versions.compile(String.replace(@sample, "Model.steps/1", "Model.steps/2"))
    end
  end

  test "a model substitution changes the reviewed digest" do
    claims = [%Answer{claim: {:law, {Geo, :short, 1}}, verdict: :proved_if}]

    digest = fn mod ->
      index = Index.new([], [], nil, %{{Geo, :steps, 1} => {mod, :steps, 1}})
      ClaimSet.digest(index, claims)
    end

    refute digest.(Short) == digest.(Long)
  end
end
