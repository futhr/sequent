defmodule Sequent.SettingsTest do
  use ExUnit.Case, async: true

  alias Sequent.Answer
  alias Sequent.Settings

  doctest Settings

  test "an empty file and an empty list say nothing" do
    for text <- ["", "# nothing yet\n", "[]"],
        do: assert(Settings.parse(text) == {:ok, %Settings{allow: [], accept: []}})
  end

  test "a folder without the file is no mistake" do
    folder = Path.join(System.tmp_dir!(), "sequent-no-settings")
    assert Settings.read(folder) == {:ok, %Settings{}}
  end

  test "mistakes are shown with their line" do
    entry = "`{Module, :name, arity, claim, \"reason\"}`"

    for {text, line, message} <- [
          {"[\n  accept: [\n    {A, :b, 0, :ensures}\n  ]\n]", 3, entry},
          {"[\n  accept: [\n    {A, :b, 0, :proved, \"x\"}\n  ]\n]", 3, entry},
          {"[\n  accept: [\n    {A, :b, 0, :law, \" \"}\n  ]\n]", 3, "needs a reason"},
          {"[accept: {A, :b}]", 1, entry},
          {"[allow: [:refuted]]", 1, "`allow:` is a list of `:proved_if`"},
          {"[allow: :unknown]", 1, "`allow:` is a list of"},
          {"[ignore: []]", 1, "there is no setting `ignore:`"},
          {"%{allow: []}", 1, "this is code"},
          {"{:allow, []}", 1, "the file holds a list"},
          {"[allow: [:unknown", 1, "missing terminator"}
        ] do
      assert {:error, error} = Settings.parse(text)
      assert error =~ message
      assert String.starts_with?(error, ".sequent.exs:#{line}: "), error
    end
  end

  test "models are read as names, in their order" do
    text =
      "[\n  models: [\n    {&Geo.near/1, &GeoModel.near/1},\n    {&:geo.far/2, &GeoModel.far/2}\n  ]\n]"

    assert {:ok, %{models: models}} = Settings.parse(text)

    assert models == [
             %{function: {Geo, :near, 1}, model: {GeoModel, :near, 1}, line: 3},
             %{function: {:geo, :far, 2}, model: {GeoModel, :far, 2}, line: 4}
           ]

    entry = "`{&Module.name/arity, &Model.name/arity}`"

    for {text, line, message} <- [
          {"[models: [{&Geo.near/1, &GeoModel.near/2}]]", 1, entry},
          {"[models: [{&near/1, &GeoModel.near/1}]]", 1, entry},
          {"[models: [\n  {Geo, GeoModel}\n]]", 2, entry},
          {"[models: [{&Geo.near(&1), &GeoModel.near/1}]]", 1, entry},
          {"[models: &Geo.near/1]", 1, entry},
          {"[models: [\n  {&A.b/1, &C.b/1},\n  {&A.b/1, &D.b/1}\n]]", 3, "two models"}
        ] do
      assert {:error, error} = Settings.parse(text)
      assert error =~ message
      assert String.starts_with?(error, ".sequent.exs:#{line}: "), error
    end
  end

  # The process would get the message if one of these were run.
  test "nothing in the file is run" do
    send = "send(:erlang.list_to_pid(~c\"#{:erlang.pid_to_list(self())}\"), :ran)"

    # The same text does send something when it is run.
    Code.eval_string(send)
    assert_received :ran

    for text <- [
          send,
          "[allow: #{send}]",
          "[accept: [{A, :b, 0, :law, \"\#{#{send}}\"}]]",
          "[accept: [{A, :b, #{send}, :law, \"x\"}]]",
          "[{#{send}, 1}]",
          "defmodule Ran do\n  #{send}\nend"
        ] do
      assert {:error, _} = Settings.parse(text)
      refute_received :ran
    end
  end

  test "only an answer without a failure can be accepted" do
    claim = {:ensures, {A, :b, 0}}
    settings = %Settings{accept: [%{claim: claim, reason: "why", line: 1}]}

    for {verdict, reason} <- [
          unknown: "why",
          proved_if: "why",
          proved_if_returns: "why",
          proved: nil,
          refuted: nil,
          aborted: nil
        ],
        do: assert(Settings.reason(settings, %Answer{claim: claim, verdict: verdict}) == reason)

    other = %Answer{claim: {:ensures, {A, :b, 1}}, verdict: :unknown}
    assert Settings.reason(settings, other) == nil
  end

  test "an entry is not needed when its claim is proved or does not exist" do
    entry = &%{claim: &1, reason: "why", line: 1}

    [proved, mixed, open, gone, elsewhere, no_module] =
      entries =
      Enum.map(
        [
          {:ensures, {A, :proved, 0}},
          {:ensures, {A, :mixed, 0}},
          {:law, {A, :open, 0}},
          {:law, {A, :gone, 0}},
          {:law, {B, :unchecked, 0}},
          {:law, {C, :any, 0}}
        ],
        entry
      )

    answers =
      for {%{claim: claim}, verdict} <- [
            {proved, :proved},
            {mixed, :proved},
            {mixed, :unknown},
            {open, :unknown}
          ],
          do: %Answer{claim: claim, verdict: verdict}

    stale = Settings.stale(%Settings{accept: entries}, answers, [A], &(&1 in [A, B]))
    assert stale == [{proved, :proved}, {gone, :gone}, {no_module, :gone}]
    refute elsewhere in Enum.map(stale, &elem(&1, 0))
  end
end
