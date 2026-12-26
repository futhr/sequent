defmodule Sequent.Reader do
  @moduledoc """
  Reads a compiled module: its functions, `@spec`s and types.

  Everything comes from the debug information in the `.beam` file. The Elixir compiler puts the program
  there after all macros are expanded, so what is read here is what was compiled. The module is not loaded
  and none of its code runs.
  """

  @enforce_keys [:module, :file, :clauses, :exports, :specs, :types]
  defstruct [:module, :file, :clauses, :exports, :specs, :types]

  @typedoc "One clause: metadata, argument patterns, guards and body, as the compiler stores them."
  @type clause :: {keyword(), [Macro.t()], [Macro.t()], Macro.t()}
  @type name :: {atom(), arity()}

  @typedoc """
  One declared signature: argument types, result type, and the types of `when` variables.
  The types are in Erlang's abstract format.
  """
  @type signature :: {[tuple()], tuple(), %{atom() => tuple()}}

  @type t :: %__MODULE__{
          module: module(),
          file: String.t() | nil,
          clauses: %{name() => [clause()]},
          exports: MapSet.t(name()),
          specs: %{name() => [signature()]},
          types: %{name() => {tuple(), [atom()]}}
        }

  @type problem :: :no_beam | :no_debug_info | {:unknown_debug_info, term()} | :not_elixir

  @doc """
  Reads a module from the code path.

      iex> {:ok, module} = Sequent.Reader.module(Keyword)
      iex> is_list(module.clauses[{:merge, 2}])
      true
  """
  @spec module(module()) :: {:ok, t()} | {:error, problem()}
  def module(module) do
    case :code.get_object_code(module) do
      {^module, binary, _} -> beam(binary)
      :error -> {:error, :no_beam}
    end
  end

  @doc "Reads a module from the contents of a `.beam` file."
  @spec beam(binary()) :: {:ok, t()} | {:error, problem()}
  def beam(binary) do
    with {:ok, module, backend, data} <- debug_info(binary),
         {:ok, definitions} <- definitions(module, backend, data) do
      {:ok, build(module, binary, definitions)}
    end
  end

  defp debug_info(binary) do
    case :beam_lib.chunks(binary, [:debug_info]) do
      {:ok, {module, [debug_info: {:debug_info_v1, backend, data}]}} ->
        {:ok, module, backend, data}

      {:ok, {_, [debug_info: :no_debug_info]}} ->
        {:error, :no_debug_info}

      {:ok, {_, [debug_info: other]}} ->
        {:error, {:unknown_debug_info, other}}

      {:error, :beam_lib, _} ->
        {:error, :no_beam}
    end
  end

  defp definitions(module, backend, data) do
    case backend.debug_info(:elixir_v1, module, data, []) do
      {:ok, map} -> {:ok, map}
      {:error, _} -> {:error, :not_elixir}
    end
  end

  defp build(module, binary, map) do
    {:ok, {_, [exports: exports]}} = :beam_lib.chunks(binary, [:exports])

    # A definition without clauses is a head that only names the arguments.
    clauses =
      for {name, _, _, clauses} <- map.definitions, clauses != [], into: %{} do
        {name, Enum.map(clauses, &without_log_positions/1)}
      end

    %__MODULE__{
      module: module,
      file: map[:relative_file] || map[:file],
      clauses: clauses,
      exports: MapSet.new(exports),
      specs: specs(binary),
      types: types(binary)
    }
  end

  defp specs(binary) do
    case Code.Typespec.fetch_specs(binary) do
      {:ok, specs} ->
        Map.new(specs, fn {name, forms} -> {name, Enum.map(forms, &signature/1)} end)

      :error ->
        %{}
    end
  end

  defp signature({:type, _, :fun, [{:type, _, :product, arguments}, result]}) do
    {arguments, result, %{}}
  end

  defp signature({:type, _, :bounded_fun, [fun, constraints]}) do
    {arguments, result, _} = signature(fun)

    variables =
      for {:type, _, :constraint, [_, [{:var, _, name}, type]]} <- constraints, into: %{} do
        {name, type}
      end

    {arguments, result, variables}
  end

  defp types(binary) do
    case Code.Typespec.fetch_types(binary) do
      {:ok, types} ->
        for {_, {name, type, variables}} <- types, into: %{} do
          {{name, length(variables)}, {type, for({:var, _, variable} <- variables, do: variable)}}
        end

      :error ->
        %{}
    end
  end

  # The file and line that a log call carries are not behaviour. Moving a line must not count as
  # an edit.
  defp without_log_positions({meta, arguments, guards, body}) do
    {meta, arguments, guards, Macro.prewalk(body, &without_log_position/1)}
  end

  defp without_log_position({{:., _, [Logger, _]} = function, meta, arguments})
       when is_list(arguments) do
    {function, meta, Macro.prewalk(arguments, &blank_position/1)}
  end

  defp without_log_position(node), do: node

  defp blank_position({:line, line}) when is_integer(line), do: {:line, 0}
  defp blank_position({:file, file}) when is_list(file) or is_binary(file), do: {:file, ~c""}
  defp blank_position(node), do: node
end
