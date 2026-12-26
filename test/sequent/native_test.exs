defmodule Sequent.NativeTest do
  use ExUnit.Case, async: true

  alias Sequent.Contract
  alias Sequent.Laws
  alias Sequent.Program
  alias Sequent.Purity
  alias Sequent.Reader
  alias Sequent.Sweep
  alias Sequent.Test.Versions

  # Each of these says that it can load a library. None of them does, so each stand-in raises here.
  @load "@on_load :load\ndef load, do: (_ = :erlang.load_nif(~c\"nowhere\", 0); :ok)"
  @body """
  @spec price(integer()) :: integer()
  def price(_), do: :erlang.nif_error(:not_loaded)
  @spec slow(integer()) :: integer()
  def slow(x), do: x + 1
  """

  @names [__MODULE__.A, __MODULE__.B, __MODULE__.C, __MODULE__.D, __MODULE__.E]

  # What the source says, and which functions can still be read.
  @modules [
    {"a library, and nothing about which functions it has", @load <> "\n" <> @body, []},
    {"a list of these functions", "@nifs [price: 1]\n" <> @load <> "\n" <> @body,
     [load: 0, slow: 1]},
    {"only a stand-in", @body, []},
    {"a name that is put together",
     "def go(m), do: apply(m, :load_nif, [~c\"x\", 0])\n" <>
       "@spec slow(integer()) :: integer()\ndef slow(x), do: x + 1", []},
    {"nothing of that kind", "@spec slow(integer()) :: integer()\ndef slow(x), do: x + 1",
     [slow: 1]}
  ]

  test "a function that a library can replace has no code, and is never run" do
    for {{what, source, readable}, module} <- Enum.zip(@modules, @names) do
      binary = compile(module, source)
      {:ok, read} = Reader.beam(binary)

      names =
        read.clauses |> Map.keys() |> Enum.reject(&match?({:__info__, _}, &1)) |> Enum.sort()

      assert {what, names} == {what, readable}
      assert {what, read.problem} == {what, if(readable == [slow: 1], do: nil, else: :native)}
      # What it promises is still there.
      assert is_map_key(read.specs, {:slow, 1})

      program = Program.new(new: [binary])
      refute Purity.pure?(program, {:new, module, :price, 1})
      assert Purity.pure?(program, {:new, module, :slow, 1}) == {:slow, 1} in readable

      assert Sweep.functions(program, [module]) ==
               for({:slow, 1} <- readable, do: {:new, module, :slow, 1})
    end
  end

  test "contracts of such a function are read, and @trusted says that they hold" do
    contracts = "use Sequent\n@ensures result >= 0\n"

    for {module, trust, verdict} <- [
          {__MODULE__.Doubted, "", :unknown},
          {__MODULE__.Trusted, "@trusted \"tested in C\"\n", :proved_if}
        ] do
      binary = compile(module, contracts <> trust <> @body)
      program = Program.new(new: [binary])

      assert [%{kind: :ensures} | _] =
               Enum.filter(Contract.all(program, module), &(&1.kind == :ensures))

      {:ok, %{answers: [answer]}} = Laws.run(program, Laws.goals(program, [module]), runs: 20)
      assert {answer.verdict, answer.example} == {verdict, nil}
    end
  end

  defmodule Transform do
    @moduledoc false
    def parse_transform(forms, _), do: forms
  end

  test "a module that is transformed after it was read has no code" do
    module = __MODULE__.Transformed
    transform = "@compile {:parse_transform, #{inspect(Transform)}}\n"

    {:ok, read} = module |> compile(transform <> "def slow(x), do: x + 1") |> Reader.beam()
    assert {read.problem, read.clauses} == {:transformed, %{}}
  end

  defp compile(module, source) do
    [binary] = Versions.compile("defmodule #{inspect(module)} do\n#{source}\nend")
    binary
  end
end
