defmodule Sequent.Identity do
  @moduledoc """
  Identifies functions by their compiled definitions across revisions.

  Without an earlier version this is simple: a function is known by its module, name and arity.

  When two versions are compared, a function is known by its content. Two functions are one if they have the same
  text and call the same functions, wherever they live and whatever they are called. That is how a helper
  that was moved or renamed is recognised.

  "Call the same functions" goes round in circles when functions call each other. So the functions are first
  sorted into groups by their own text, and a group is split as long as two of its members call functions from
  different groups. What is left together at the end cannot be told apart by any run.

  The text of a function leaves out positions, also those inside quoted code, and numbers variables as they appear.
  Everything else counts: `1` and `1.0` differ, and so do `x::binary` and `x::bitstring`.
  """

  alias Sequent.Primitives.Patterns
  alias Sequent.Program
  alias Sequent.Reader

  @typedoc "Code without positions and names, with numbers in place of the functions that it calls."
  @type text :: term()

  @typedoc "What a function is known by."
  @type key ::
          {:function, module(), atom(), arity()}
          | {:function, Program.side(), module(), atom(), arity()}
          | {:content, pos_integer()}

  @typep reading :: %{
           program: Program.t(),
           side: Program.side(),
           module: module(),
           outer?: (term() -> boolean()),
           variables: %{term() => non_neg_integer()},
           outer: [term()],
           calls: [Program.function_id()]
         }

  # -- Identity ----------------------------------------------------------------------------------

  @doc "What a function is known by. `index/2` must have run when two versions are compared."
  @spec of(Program.t(), Program.function_id()) :: key()
  def of(program, {side, module, name, arity}) do
    function = {Program.side_of(program, side, module), module, name, arity}

    case Program.recall(program, {:content, function}) do
      {:ok, number} -> {:content, number}
      :error -> by_name(program, function)
    end
  end

  # Without readable code there is only the name. If the machine code of the module changed, the function may have
  # changed too, so then the version is part of what it is known by.
  defp by_name(program, {side, module, name, arity}) do
    if Program.two_versions?(program, module) and not Program.same_code?(program, module) and
         could_exist?(program, {side, module, name, arity}),
       do: {:function, side, module, name, arity},
       else: {:function, module, name, arity}
  end

  # In a module that can be read, a function that is not there does not exist, apart from those that every module has.
  defp could_exist?(program, {_, module, name, _}) do
    name in [:__info__, :module_info] or
      Enum.any?(
        [:new, :old],
        &(Program.problem(program, &1, module) not in [nil, :not_in_version])
      )
  end

  @doc "Do both versions have a function with this content?"
  @spec shared?(Program.t(), key()) :: boolean()
  def shared?(program, {:content, number}),
    do: Program.recall(program, {:shared, number}) == {:ok, true}

  def shared?(_, _), do: false

  @doc """
  Finds out which functions of the two versions are the same.

  `aliases` maps functions to others that were proved to behave the same. A call to the first then counts as a call
  to the second.
  """
  @spec index(Program.t(), %{Program.function_id() => Program.function_id()}) :: :ok
  def index(program, aliases \\ %{}) do
    functions = both_versions(program)

    texts =
      Map.new(functions, fn function ->
        {text, calls} = text(program, function)
        {function, {text, Enum.map(calls, &Map.get(aliases, &1, &1))}}
      end)

    groups = texts |> number(fn {text, _} -> text end) |> split(texts, program)

    groups =
      Enum.reduce(aliases, groups, fn {from, to}, groups -> Map.put(groups, from, groups[to]) end)

    sides = Enum.group_by(groups, &elem(&1, 1), fn {function, _} -> elem(function, 0) end)

    for {function, number} <- groups, do: Program.put(program, {:content, function}, number)

    for {number, sides} <- sides,
        do: Program.put(program, {:shared, number}, :new in sides and :old in sides)

    :ok
  end

  defp both_versions(program) do
    for side <- [:new, :old],
        module <- Program.modules(program, side),
        {name, arity} <- Program.functions(program, side, module),
        do: {side, module, name, arity}
  end

  # Equal values get equal numbers. The order of the functions decides which, so a run can be repeated.
  defp number(texts, value) do
    {groups, _} =
      texts
      |> Enum.sort_by(&elem(&1, 0))
      |> Enum.map_reduce(%{}, fn {function, text}, seen ->
        value = value.(text)
        seen = Map.put_new(seen, value, map_size(seen) + 1)
        {{function, seen[value]}, seen}
      end)

    Map.new(groups)
  end

  defp split(groups, texts, program) do
    texts = Map.new(texts, fn {function, {_, calls}} -> {function, {groups[function], calls}} end)
    split(groups, texts, program, count(groups))
  end

  defp split(groups, texts, program, count) do
    next =
      number(texts, fn {text, calls} ->
        {text, Enum.map(calls, &(groups[&1] || by_name(program, &1)))}
      end)

    case count(next) do
      ^count -> groups
      more -> split(next, texts, program, more)
    end
  end

  defp count(groups), do: groups |> Map.values() |> Enum.uniq() |> length()

  @doc """
  Was the function itself edited?

  Texts are compared with `===`, so a change from `1` to `1.0` is an edit. Its callees are compared by name, so an edit
  deep down does not count for every caller. The defaults of a struct count as part of the text that builds one.
  """
  @spec edited?(Program.t(), {module(), atom(), arity()}) :: boolean()
  def edited?(program, {module, name, arity}) do
    own_text(program, {:new, module, name, arity}) !==
      own_text(program, {:old, module, name, arity})
  end

  defp own_text(program, function) do
    {text, calls} = text(program, function)

    {text,
     Enum.map(calls, fn
       {_, _, :__struct__, 0} = defaults when defaults != function -> text(program, defaults)
       {_, module, name, arity} -> {module, name, arity}
     end)}
  end

  # -- Text --------------------------------------------------------------------------------------

  @doc "The text of a function, and the functions that it calls, in order."
  @spec text(Program.t(), Program.function_id()) :: {text(), [Program.function_id()]}
  def text(program, {side, module, _, _} = function) do
    Program.remember(program, {:text, function}, fn ->
      parts =
        for {_, arguments, guards, body} <- Program.clauses(program, function) || [],
            do: [arguments, guards, body]

      {text, calls, []} = read(program, side, module, parts, fn _ -> false end)
      {text, calls}
    end)
  end

  @doc """
  The text of a piece of code that stands in `module`, the functions it calls, and the variables it takes from
  outside, each in order of appearance.
  """
  @spec read(Program.t(), Program.side(), module(), Macro.t(), (term() -> boolean())) ::
          {text(), [Program.function_id()], [term()]}
  def read(program, side, module, code, outer?) do
    reading = %{
      program: program,
      side: side,
      module: module,
      outer?: outer?,
      variables: %{},
      outer: [],
      calls: []
    }

    {text, reading} = walk(code, reading)
    {text, Enum.reverse(reading.calls), Enum.reverse(reading.outer)}
  end

  # Everything that this returns for a node is a tuple with a tag, so no literal can be mistaken for it.
  @spec walk(Macro.t(), reading()) :: {text(), reading()}
  defp walk({name, _, context} = variable, reading) when is_atom(name) and is_atom(context) do
    key = Reader.variable(variable)

    case reading.variables do
      %{^key => number} ->
        {{:variable, number}, reading}

      variables ->
        number = map_size(variables)
        reading = %{reading | variables: Map.put(variables, key, number)}

        if reading.outer?.(key),
          do: {{:outer, number}, %{reading | outer: [key | reading.outer]}},
          else: {{:variable, number}, reading}
    end
  end

  defp walk({:"::", _, [value, type]}, reading) do
    {value, reading} = walk(value, reading)
    {type, reading} = segment(type, reading)
    {{:segment, value, type}, reading}
  end

  defp walk({:%, _, [struct, fields]}, reading) when is_atom(struct) do
    {number, reading} = call(reading, struct, :__struct__, 0)
    {fields, reading} = walk(fields, reading)
    {{:struct, struct, number, fields}, reading}
  end

  defp walk({:super, meta, arguments}, reading) when is_list(arguments) do
    {arguments, reading} = walk(arguments, reading)

    case meta[:super] do
      {_, name} -> local(reading, name, arguments)
      _ -> {{:form, :super, arguments}, reading}
    end
  end

  defp walk({:&, _, [{:/, _, [{{:., _, [module, name]}, _, _}, arity]}]}, reading)
       when is_atom(module) and is_integer(arity) do
    if absent?(reading, module, name, arity) do
      {{:capture, {:absent, module, name, arity}}, reading}
    else
      {number, reading} = call(reading, module, name, arity)
      {{:capture, number}, reading}
    end
  end

  defp walk({:&, _, [{:/, _, [{name, _, context}, arity]}]}, reading)
       when is_atom(name) and is_atom(context) and is_integer(arity) do
    {number, reading} = call(reading, reading.module, name, arity)
    {{:capture, number}, reading}
  end

  defp walk({{:., _, [module, name]}, _, arguments}, reading)
       when is_atom(module) and is_list(arguments) do
    if absent?(reading, module, name, length(arguments)) do
      {arguments, reading} = walk(arguments, reading)
      {{:call, {:absent, module, name}, arguments}, reading}
    else
      {number, reading} = call(reading, module, name, length(arguments))
      {arguments, reading} = walk(arguments, reading)
      {{:call, number, arguments}, reading}
    end
  end

  defp walk({{:., _, [value, name]}, meta, arguments}, reading) when is_list(arguments) do
    {value, reading} = walk(value, reading)
    {arguments, reading} = walk(arguments, reading)
    {{:dot, value, name, meta[:no_parens] == true, arguments}, reading}
  end

  defp walk({{:., _, [function]}, _, arguments}, reading) when is_list(arguments) do
    {function, reading} = walk(function, reading)
    {arguments, reading} = walk(arguments, reading)
    {{:apply, function, arguments}, reading}
  end

  # An expression, before Erlang/OTP 28. Some of its bytes are left to chance.
  defp walk({:{}, _, [:re_pattern, a, b, c, bytes]}, reading) when is_binary(bytes) do
    {:re_pattern, _, _, _, cleared} = Patterns.cleared({:re_pattern, a, b, c, bytes})
    {arguments, reading} = walk([:re_pattern, a, b, c, cleared], reading)
    local(reading, :{}, arguments)
  end

  # Quoted code, written out as the tuple that it is. The lines in it are positions too.
  defp walk({:{}, _, [name, [_ | _] = quoted, last]}, reading)
       when (is_atom(name) or is_tuple(name)) and (is_atom(last) or is_list(last)) do
    arguments = [name, Enum.reject(quoted, &position?/1), last]
    {arguments, reading} = walk(arguments, reading)
    local(reading, :{}, arguments)
  end

  defp walk({name, _, arguments}, reading) when is_atom(name) and is_list(arguments) do
    {arguments, reading} = walk(arguments, reading)
    local(reading, name, arguments)
  end

  defp walk({left, right}, reading) do
    {left, reading} = walk(left, reading)
    {right, reading} = walk(right, reading)
    {{:pair, left, right}, reading}
  end

  defp walk(nodes, reading) when is_list(nodes), do: Enum.map_reduce(nodes, reading, &walk/2)
  defp walk(node, reading) when is_tuple(node) or is_map(node), do: {{:literal, node}, reading}
  defp walk(literal, reading), do: {literal, reading}

  defp position?({key, line}) when key in [:line, :column] and is_integer(line), do: true
  defp position?({:keep, {file, line}}) when is_binary(file) and is_integer(line), do: true
  defp position?(_), do: false

  # The size of a segment is an expression. The rest of its type is made of words that look like variables.
  defp segment({:size, _, [size]}, reading) do
    {size, reading} = walk(size, reading)
    {{:size, size}, reading}
  end

  defp segment({name, _, arguments}, reading) when is_atom(name) and is_list(arguments) do
    {arguments, reading} = Enum.map_reduce(arguments, reading, &segment/2)
    {{:type, name, arguments}, reading}
  end

  defp segment({name, _, context}, reading) when is_atom(name) and is_atom(context) do
    {{:type, name}, reading}
  end

  defp segment(literal, reading), do: {literal, reading}

  defp local(reading, name, arguments) do
    arity = length(arguments)

    if Program.defined?(reading.program, {reading.side, reading.module, name, arity}) do
      {number, reading} = call(reading, reading.module, name, arity)
      {{:call, number, arguments}, reading}
    else
      {{:form, name, arguments}, reading}
    end
  end

  # A call that names the module does not reach a private function, so it matters whether one is public.
  defp absent?(reading, module, name, arity),
    do: Program.absent?(reading.program, {reading.side, module, name, arity})

  defp call(reading, module, name, arity) do
    side = Program.side_of(reading.program, reading.side, module)
    {length(reading.calls), %{reading | calls: [{side, module, name, arity} | reading.calls]}}
  end
end
