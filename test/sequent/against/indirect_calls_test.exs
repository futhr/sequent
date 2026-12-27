defmodule Sequent.Against.IndirectCallsTest do
  use ExUnit.Case, async: true

  alias Sequent.Against
  alias Sequent.Against.Changes
  alias Sequent.Against.IndirectCalls
  alias Sequent.Identity
  alias Sequent.Test.Versions

  @moduletag :soundness

  @up "def compare(a, b), do: if(a < b, do: :lt, else: :gt)"
  @down "def compare(a, b), do: if(a > b, do: :lt, else: :gt)"
  @up_again "def compare(a, b), do: if(b > a, do: :lt, else: :gt)"

  # `f` is written in another way, and does the same as long as the rest does.
  defp versions(before, now, {old, new}) do
    module = &"defmodule Lately do\n#{&1}\n#{&2}\nend"
    Versions.program(module.(before, old), module.(now, new))
  end

  defp answer(before, now, rest) do
    program = versions(before, now, rest)
    {:ok, answers} = Against.run(program, Changes.list(program).edited, jobs: 4)
    Enum.find(answers, &match?({:same, {Lately, :f, _}}, &1.claim))
  end

  describe "a module that says how to compare" do
    for {name, call} <- [
          given: "Enum.sort(x, __MODULE__)",
          with_a_direction: "Enum.sort(x, {:desc, __MODULE__})",
          in_a_variable: "then(__MODULE__, fn m -> Enum.max(x, m) end)",
          called: "then(__MODULE__, fn m -> m.compare(x, 1) end)",
          by_name: "apply(__MODULE__, :compare, [x, 1])"
        ] do
      test "is a condition when it was changed: #{name}" do
        {before, now} =
          {"def f(x), do: [#{unquote(call)}] ++ []", "def f(x), do: [#{unquote(call)}]"}

        assert %{verdict: :proved_if, assumptions: [same: {Lately, :compare, 2}]} =
                 answer(before, now, {@up, @down})

        assert %{verdict: :proved, assumptions: []} = answer(before, now, {@up, @up_again})
        assert %{verdict: :proved, assumptions: []} = answer(before, now, {@up, @up})
      end
    end

    test "can also come from outside" do
      assert %{verdict: :proved_if, assumptions: [same: {Lately, :compare, 2}]} =
               answer(
                 "def f(x, m), do: [m.compare(x, 1)] ++ []",
                 "def f(x, m), do: [m.compare(x, 1)]",
                 {@up, @down}
               )
    end

    test "counts when a function in between was not edited" do
      between = "def g(x), do: Enum.sort(x, __MODULE__)\n"

      assert %{verdict: :proved_if, assumptions: [same: {Lately, :compare, 2}]} =
               answer(
                 "def f(x), do: [g(x)] ++ []",
                 "def f(x), do: [g(x)]",
                 {between <> @up, between <> @down}
               )
    end

    test "counts when it was not edited, but calls something that was" do
      own = "def compare(a, b), do: g(a, b)\n"
      [up, down] = for code <- [@up, @down], do: own <> String.replace(code, "compare", "g")

      assert %{verdict: :proved_if, assumptions: [same: {Lately, :g, 2}]} =
               answer(
                 "def f(x), do: [Enum.sort(x, __MODULE__)] ++ []",
                 "def f(x), do: [Enum.sort(x, __MODULE__)]",
                 {up, down}
               )
    end
  end

  describe "a protocol" do
    @before ~S|def f(x), do: ["#{x}"] ++ []|
    @now ~S|def f(x), do: ["#{x}"]|

    defp text(value),
      do: "defstruct [:a]\ndefimpl String.Chars do\ndef to_string(_), do: #{inspect(value)}\nend"

    test "leads to its implementations" do
      assert %{verdict: :proved_if, assumptions: [same: {String.Chars.Lately, :to_string, 1}]} =
               answer(@before, @now, {text("a"), text("b")})

      assert %{verdict: :proved, assumptions: []} = answer(@before, @now, {text("a"), text("a")})
    end

    test "gets a new meaning for a type that was there before" do
      assert %{verdict: :proved_if, assumptions: [same: {String.Chars.Lately, :to_string, 1}]} =
               answer(@before, @now, {"defstruct [:a]", text("b")})
    end

    test "does not lead to other functions of that name" do
      assert %{verdict: :proved, assumptions: []} =
               answer(@before, @now, {"def to_string(_), do: 1", "def to_string(_), do: 2"})
    end
  end

  describe "the defaults of a struct" do
    @defaults {"defstruct a: 1", "defstruct a: 2"}

    test "count when nobody knows which struct it is" do
      assert %{verdict: :proved_if, assumptions: [{:same, {Lately, :__struct__, _}} | _]} =
               answer(
                 "def f(x, m), do: [struct(m, x)] ++ []",
                 "def f(x, m), do: [struct(m, x)]",
                 @defaults
               )
    end

    # On its way, `inspect/2` calls `struct/2` with the options, which are a struct already.
    test "do not count where the library makes a struct of its own" do
      program = versions("def f(x), do: inspect(x)", "def f(x), do: inspect(x)", @defaults)
      Identity.index(program)
      assert IndirectCalls.changed(program, {Lately, :f, 1}) == []
    end
  end

  test "what the library calls with `apply/3` is the outside world" do
    log = "require Logger\n"

    assert %{verdict: :proved, assumptions: []} =
             answer(
               log <> "def f(x), do: (Logger.info(x); [x] ++ [])",
               log <> "def f(x), do: (Logger.info(x); [x])",
               {"def g, do: 1", "def g, do: 2"}
             )
  end

  test "a helper that took the place of another has to do the same without any condition" do
    helper = &"def #{&1}(x), do: Enum.sort(x, __MODULE__)\n"

    assert %{verdict: verdict, assumptions: assumptions} =
             answer(
               "def f(x), do: g(x)",
               "def f(x), do: h(x)",
               {helper.("g") <> @up, helper.("h") <> @down}
             )

    assert verdict != :proved
    if verdict == :proved_if, do: assert({:same, {Lately, :compare, 2}} in assumptions)
  end

  test "a module that is only in one version is no argument for both" do
    f = "def f(x, m), do: m.compare(x, 1)"
    other = "defmodule Lately.New do\n#{@up}\nend\n"

    program =
      Versions.program(
        "defmodule Lately do\n#{f}\nend",
        other <> "defmodule Lately do\n#{f}\nend"
      )

    Identity.index(program)
    assert IndirectCalls.changed(program, {Lately, :f, 2}) == []
  end
end
