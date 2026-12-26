defmodule Sequent.ReaderTest do
  use ExUnit.Case, async: true

  alias Sequent.Reader

  @source "@spec next(integer()) :: integer()\n  def next(x), do: x + 1"

  defp compile(name, options \\ "") do
    # `mix test` switches this off.
    Code.put_compiler_option(:debug_info, true)
    code = "defmodule Sequent.ReaderTest.#{name} do\n  #{options}\n  #{@source}\nend"
    [{module, binary}] = Code.compile_string(code, "lib/next.ex")
    :code.purge(module)
    :code.delete(module)
    binary
  end

  # The same file with another chunk for its code.
  defp with_debug_info(binary, term) do
    {:ok, module, chunks} = :beam_lib.all_chunks(binary)
    chunks = List.keystore(chunks, ~c"Dbgi", 0, {~c"Dbgi", :erlang.term_to_binary(term)})
    {:ok, changed} = :beam_lib.build_module(chunks)
    assert {:ok, {^module, _}} = :beam_lib.chunks(changed, [:debug_info])
    changed
  end

  defp problem(binary) do
    {:ok, read} = Reader.beam(binary)
    if read.problem, do: assert(read.clauses == %{})
    read.problem
  end

  test "reads a module that was compiled as usual" do
    assert problem(compile("Usual")) == nil
  end

  test "says why the code of a module is not there" do
    assert "Blind" |> compile("@compile {:debug_info, false}") |> problem() == :no_debug_info
    {:ok, {_, stripped}} = "Stripped" |> compile() |> :beam_lib.strip()
    assert problem(stripped) == :no_debug_info
  end

  test "does not guess at a form that it does not know" do
    binary = compile("Later")
    later = {:debug_info_v1, :elixir_erl, {:elixir_v9, %{}, []}}
    assert binary |> with_debug_info(later) |> problem() == {:unknown_debug_info, :elixir_v9}
    other = {:debug_info_v2, :elixir_erl, %{}}
    assert binary |> with_debug_info(other) |> problem() == {:unknown_debug_info, :debug_info_v2}
    gone = {:debug_info_v1, :no_such_backend, {:code, []}}
    assert binary |> with_debug_info(gone) |> problem() == {:unknown_debug_info, :code}
  end

  test "knows a module in another language, and what is no module" do
    assert :lists |> :code.which() |> File.read!() |> problem() == :not_elixir
    assert Reader.beam("not a module") == {:error, :no_beam}
  end
end
