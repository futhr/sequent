defmodule Sequent.Twin do
  @moduledoc """
  A second copy of a module, in which contracts, laws and private functions can be called.

  The compiler leaves laws and contracts out of the machine code, because nothing calls them. They are still in the debug
  information. The twin is made from that: the same code under another name, with everything public. It exists only in
  memory.

  Code in the twin calls its own copy of a function when the source names it without its module. The two copies are the same
  code, so that makes no difference.
  """

  # The names come from modules of the project.
  # credo:disable-for-this-file Credo.Check.Warning.UnsafeToAtom

  alias Sequent.Peer
  alias Sequent.Program
  alias Sequent.Reads

  @typedoc """
  One thing to run: `requires` and `ensures` are the names of conditions in the twin, and `call` is the function in between.
  """
  @type plan :: %{
          twin: module(),
          requires: [atom()],
          call: {module(), atom()} | nil,
          ensures: atom() | nil
        }

  @typedoc "What came of it. `judged` is what the condition gave for the result."
  @type done ::
          :not_allowed
          | {:called, term()}
          | {:called, term(), judged :: {:returned, term()} | {:raised, String.t()}}

  # -- Making it ---------------------------------------------------------------------------------

  @doc """
  Makes the twins of some modules and loads them where code of the project runs: in a `Sequent.Peer`, or else in this VM.

  A module without readable debug information has no twin. Its laws are then not run.
  """
  @spec prepare(Program.t(), [module()], Peer.t() | nil) :: :ok
  def prepare(program, modules, peer) do
    missing =
      for module <- Enum.uniq(modules),
          Program.recall(program, {:twin, module}) == :error,
          do: module

    twins =
      missing
      |> Task.async_stream(&{&1, build(Program.beam(program, &1))}, timeout: :infinity)
      |> Enum.map(fn {:ok, made} -> made end)

    binaries = for {_, {:ok, twin}} <- twins, do: twin
    loaded = if peer, do: Peer.add(peer, binaries), else: load(binaries)

    for {module, made} <- twins do
      name = with {:ok, {name, _}} <- made, true <- name in loaded, do: name, else: (_ -> nil)
      # A twin that could not be made may be possible in the next version of the module.
      Program.put(
        program,
        {:twin, module},
        name,
        if(name, do: %{}, else: %{{:all, module, nil} => true})
      )
    end

    :ok
  end

  @doc "The twin of a module, or `nil` when there is none."
  @spec of(Program.t(), module()) :: module() | nil
  def of(program, module) do
    case Program.recall(program, {:twin, module}) do
      {:ok, twin} ->
        twin

      :error ->
        Reads.note(:unknown)
        nil
    end
  end

  @doc "Compiles the twin from the contents of a `.beam` file."
  @spec build(binary() | nil) :: {:ok, {module(), binary()}} | :error
  def build(nil), do: :error

  def build(binary) do
    with {:ok, {module, [debug_info: {:debug_info_v1, backend, {:elixir_v1, map, specs}}]}} <-
           :beam_lib.chunks(binary, [:debug_info]),
         {:ok, forms} <-
           backend.debug_info(:erlang_v1, module, {:elixir_v1, public(map), specs}, []),
         twin = :"#{module} (twin)",
         {:ok, ^twin, compiled} <- compile(forms, twin) do
      {:ok, {twin, compiled}}
    else
      _ -> :error
    end
  end

  # Private functions that nothing calls are dropped on the way to machine code, so none may be private.
  defp public(map) do
    definitions =
      for {name, kind, meta, clauses} <- map.definitions,
          do: {name, if(kind == :defp, do: :def, else: kind), meta, clauses}

    %{map | definitions: definitions} |> Map.replace(:unreachable, [])
  end

  # What the project tells the compiler could run code here, and `on_load` belongs to the module itself.
  defp compile(forms, twin) do
    forms =
      for form <- forms,
          not match?({:attribute, _, name, _} when name in [:compile, :on_load], form) do
        case form do
          {:attribute, line, :module, _} -> {:attribute, line, :module, twin}
          other -> other
        end
      end

    case :compile.forms(forms, [:nowarn_export_all, :export_all]) do
      {:ok, module, binary} -> {:ok, module, binary}
      {:ok, module, binary, _} -> {:ok, module, binary}
      _ -> :error
    end
  end

  @doc false
  @spec load([{module(), binary()}]) :: [module()]
  def load(twins) do
    for {twin, binary} <- twins, same?(twin, binary) or loaded?(twin, binary), do: twin
  end

  # Loading a module twice stops every process that still runs the first copy.
  defp same?(twin, binary) do
    {:ok, {_, digest}} = :beam_lib.md5(binary)
    :erlang.module_loaded(twin) and twin.module_info(:md5) == digest
  end

  defp loaded?(twin, binary),
    do: match?({:module, _}, :code.load_binary(twin, ~c"sequent", binary))

  # -- Running it --------------------------------------------------------------------------------

  @doc """
  Runs one plan with some arguments: the conditions, then the call, then the condition on its result.

  A condition is met only by exactly `true`. One that raises is not met.
  """
  @spec perform(plan(), [term()]) :: done()
  def perform(plan, arguments) do
    cond do
      not Enum.all?(plan.requires, &(judge(plan.twin, &1, arguments) == {:returned, true})) ->
        :not_allowed

      plan.call == nil ->
        {:called, nil}

      true ->
        {module, name} = plan.call
        result = apply(module, name, arguments)

        if plan.ensures,
          do: {:called, result, judge(plan.twin, plan.ensures, Enum.concat(arguments, [result]))},
          else: {:called, result}
    end
  end

  defp judge(twin, name, arguments) do
    {:returned, apply(twin, name, arguments)}
  rescue
    exception -> {:raised, "#{inspect(exception.__struct__)}: #{Exception.message(exception)}"}
  catch
    kind, reason -> {:raised, "#{kind} #{inspect(reason)}"}
  end
end
