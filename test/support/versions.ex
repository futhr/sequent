defmodule Sequent.Test.Versions do
  @moduledoc "Compiles two versions of some modules, for tests that compare them."

  alias Sequent.Program

  @doc """
  The bytes of the compiled modules in a piece of source code.

  The modules are not left behind in the VM, so two versions can have the same names.
  """
  @spec compile(String.t()) :: [binary()]
  def compile(source) do
    :global.trans({__MODULE__, self()}, fn ->
      # `mix test` switches this off, and without it the code cannot be read back.
      before = Code.get_compiler_option(:debug_info)
      Code.put_compiler_option(:debug_info, true)

      try do
        {bytes, _} = ExUnit.CaptureIO.with_io(:stderr, fn -> compile_all(source) end)
        bytes
      after
        Code.put_compiler_option(:debug_info, before)
      end
    end)
  end

  defp compile_all(source) do
    for {module, bytes} <- Code.compile_string(source, "lib/example.ex") do
      :code.purge(module)
      :code.delete(module)
      bytes
    end
  end

  @doc "A program with two versions."
  @spec program(String.t(), String.t(), keyword()) :: Program.t()
  def program(old, new, opts \\ []),
    do: Program.new([old: compile(old), new: compile(new)] ++ opts)

  @doc "A program with one version of some source code."
  @spec single(String.t(), keyword()) :: Program.t()
  def single(source, opts \\ []), do: Program.new([new: compile(source)] ++ opts)
end
