defmodule Sequent.Reader do
  @moduledoc """
  Reads a compiled module: its functions, `@spec`s and types.

  Everything comes from the debug information in the `.beam` file. The Elixir compiler puts the program
  there after all macros are expanded, so what is read here is what was compiled. The module is not loaded
  and none of its code runs.

  Each anonymous function in the code gets a number, under `:sequent` in its metadata. The VM treats two
  functions that were written in different places as different, even when their text is equal, so the
  place has to be known.

  A module that was not written in Elixir has no clauses here, but its `@spec`s and types are read.

  In two cases the program in the debug information is not the one that runs. A module can load a library that was written in C
  or Rust, which then takes the place of some functions. What the source has for them is only a stand-in. `@nifs` says which
  functions these are, and without it they can be all of them. And a `parse_transform` changes the program after it was written
  to the debug information. Such functions have no clauses here either. So they count as unknown, and are never run.
  """

  alias Sequent.Contract

  @enforce_keys [:module, :file, :clauses, :exports, :specs, :types, :digest]
  defstruct [:module, :file, :clauses, :exports, :specs, :types, :digest, :problem]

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
          types: %{name() => type()},
          digest: binary(),
          problem: problem() | nil
        }

  @typedoc "A named type: its definition, its parameters, and whether it is `:opaque` to other modules."
  @type type :: {tuple(), [atom()], :type | :opaque | :typep}

  @typedoc """
  Why a module cannot be read. `:no_debug_info` is one that was written in Elixir, and compiled so that its code is not in the file.
  `:not_elixir` is one in another language, and `:native` one of which a part is replaced by a library in C.
  """
  @type problem ::
          :no_beam
          | :no_debug_info
          | {:unknown_debug_info, term()}
          | :not_elixir
          | :native
          | :transformed

  @doc """
  Reads a module from the code path.

      iex> {:ok, module} = Sequent.Reader.module(Keyword)
      iex> is_list(module.clauses[{:merge, 2}])
      true
  """
  @spec module(module()) :: {:ok, t()} | {:error, problem()}
  def module(module) do
    case loaded(module) || :code.get_object_code(module) do
      {^module, binary, _} -> beam(binary)
      :error -> {:error, :no_beam}
    end
  end

  # The VM knows where a loaded module came from. The other way goes through the one process that loads all code. It looks in
  # each folder of the code path, while everybody else waits.
  defp loaded(module) do
    with {:file, [_ | _] = path} <- :code.is_loaded(module),
         true <- Path.basename(path) == "#{module}.beam",
         {:ok, binary} <- :file.read_file(path, [:raw]),
         do: {module, binary, path},
         else: (_ -> nil)
  end

  @doc """
  Reads a module from the contents of a `.beam` file. When its code cannot be read, `problem` says why, and there are no clauses.
  """
  @spec beam(binary()) :: {:ok, t()} | {:error, :no_beam}
  def beam(binary) do
    case :beam_lib.chunks(binary, [:exports]) do
      {:ok, {module, [exports: exports]}} -> {:ok, read(binary, module, exports)}
      {:error, :beam_lib, _} -> {:error, :no_beam}
    end
  end

  @doc """
  What identifies a variable inside one function: its name and its version.

  The compiler gives each new binding its own version, so `x = 1` and a later `x = 2` are two variables.
  """
  @spec variable({atom(), keyword(), atom()}) :: {atom(), term()}
  def variable({name, meta, context}) do
    {name, meta[:version] || {meta[:counter], context}}
  end

  @doc """
  A type, or several, without the lines on which they stand.

      iex> Sequent.Reader.without_positions({:type, 7, :list, [{:remote_type, {8, 3}, [{:atom, 8, String}, {:atom, 8, :t}, []]}]})
      {:type, 0, :list, [{:remote_type, 0, [{:atom, 0, String}, {:atom, 0, :t}, []]}]}
  """
  @spec without_positions(term()) :: term()
  def without_positions({kind, _, part}), do: {kind, 0, without_positions(part)}

  def without_positions({kind, _, name, parts}),
    do: {kind, 0, without_positions(name), without_positions(parts)}

  def without_positions({kind, _, operator, left, right}),
    do: {kind, 0, operator, without_positions(left), without_positions(right)}

  def without_positions(types) when is_list(types), do: Enum.map(types, &without_positions/1)
  def without_positions(other), do: other

  defp read(binary, module, exports) do
    with {:ok, backend, data} <- debug_info(binary),
         {:ok, definitions} <- definitions(module, backend, data, exports) do
      build(module, binary, definitions, nil)
    else
      {:error, problem} -> build(module, binary, %{definitions: []}, problem)
    end
  end

  defp debug_info(binary) do
    case :beam_lib.chunks(binary, [:debug_info]) do
      {:ok, {_, [debug_info: {:debug_info_v1, backend, data}]}} ->
        {:ok, backend, data}

      {:ok, {_, [debug_info: other]}} when is_tuple(other) ->
        {:error, {:unknown_debug_info, tag(other)}}

      # A release can leave out this part of the file.
      _ ->
        {:error, :no_debug_info}
    end
  end

  defp definitions(module, backend, data, exports) do
    asked =
      if Code.ensure_loaded?(backend) and function_exported?(backend, :debug_info, 4),
        do: backend.debug_info(:elixir_v1, module, data, []),
        else: :error

    case asked do
      {:ok, map} -> if transformed?(map), do: {:error, :transformed}, else: {:ok, map}
      _ -> {:error, unread(data, {:__info__, 1} in exports)}
    end
  end

  # Every module that Elixir compiles has `__info__/1`.
  defp unread(_, false), do: :not_elixir
  defp unread(:none, true), do: :no_debug_info
  defp unread(data, true), do: {:unknown_debug_info, data |> tag() |> tag()}

  defp tag(data) when is_tuple(data) and data != {}, do: elem(data, 0)
  defp tag(data), do: if(is_atom(data), do: data)

  defp transformed?(map) do
    Enum.any?(
      map.compile_opts,
      &match?({option, _} when option in [:parse_transform, :core_transform], &1)
    )
  end

  defp build(module, binary, map, problem) do
    {:ok, {_, [exports: exports, atoms: atoms]}} =
      :beam_lib.chunks(binary, [:exports, :atoms])

    native = native(map, atoms)
    # Elixir would ask the part that wrote it for the types, and that may not be there.
    unknown? = match?({:unknown_debug_info, _}, problem)

    # A definition without clauses is a head that only names the arguments.
    clauses =
      for {name, _, _, clauses} <- map.definitions,
          clauses != [],
          not native?(native, name),
          into: %{} do
        {name, clauses |> Enum.map(&without_log_positions/1) |> number_functions()}
      end

    %__MODULE__{
      module: module,
      file: map[:relative_file] || map[:file],
      clauses: clauses,
      exports: MapSet.new(exports),
      specs: if(unknown?, do: %{}, else: specs(binary)),
      types: if(unknown?, do: %{}, else: types(binary)),
      digest: digest(binary),
      problem: problem || if(native != [], do: :native)
    }
  end

  # The functions that a native library can take the place of. Only code of the module itself can load one, so then one of these
  # names is among its atoms.
  defp native(map, atoms) do
    case for({:nifs, names} <- Map.get(map, :attributes, []), name <- names, do: name) do
      [] -> if Enum.any?(atoms, &(elem(&1, 1) in [:load_nif, :nif_error])), do: :all, else: []
      names -> names
    end
  end

  # Nothing calls what `Sequent.Contract` keeps, so the compiler left it out, and no library can replace it.
  defp native?(:all, {name, _}), do: not Contract.kept?(name)
  defp native?(names, name), do: name in names

  # Equal digests mean equal machine code.
  defp digest(binary) do
    {:ok, {_, digest}} = :beam_lib.md5(binary)
    digest
  end

  defp specs(binary) do
    case Code.Typespec.fetch_specs(binary) do
      {:ok, specs} ->
        specs
        |> Map.new(fn {name, forms} -> {name, Enum.map(forms, &signature/1)} end)
        |> Map.merge(types_of_laws(binary))

      :error ->
        %{}
    end
  end

  # `Sequent.Contract` keeps the types of a law as a type with the name of the law.
  defp types_of_laws(binary) do
    {:ok, types} = Code.Typespec.fetch_types(binary)

    for {_, {name, form, []}} <- types, Contract.kept?(name), into: %{} do
      {arguments, _, _} = signature = signature(form)
      {{name, length(arguments)}, [signature]}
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
        for {kind, {name, type, variables}} <- types, not Contract.kept?(name), into: %{} do
          parameters = for {:var, _, variable} <- variables, do: variable
          {{name, length(variables)}, {type, parameters, kind}}
        end

      :error ->
        %{}
    end
  end

  defp number_functions(clauses) do
    {clauses, _} =
      Enum.map_reduce(clauses, 0, fn {meta, arguments, guards, body}, number ->
        {body, number} = Macro.prewalk(body, number, &number_function/2)
        {{meta, arguments, guards, body}, number}
      end)

    clauses
  end

  defp number_function({form, meta, arguments}, number)
       when form in [:fn, :&] and is_list(arguments) do
    {{form, [{:sequent, number} | meta], arguments}, number + 1}
  end

  defp number_function(node, number), do: {node, number}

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
