defmodule Sequent.Contract do
  @moduledoc """
  Stores contracts in BEAM debug information without adding runtime checks.

  Each one becomes a private function that nothing calls. The compiler drops such a function from the machine code and
  keeps it in the debug information, and that is where `mix sequent` finds it.

  The name of that function says what it is: the kind, the function it belongs to, and a number when there are several of a
  kind. It never holds a line number, so moving a contract does not make it another one.

  The types of a law's arguments are kept as a hidden type of the same name. A `@spec` would be the natural place, but the
  compiler drops the `@spec` of a function that nothing calls.
  """

  # The names come from the code that is compiled or read, and become the names of functions in it.
  # credo:disable-for-this-file Credo.Check.Warning.UnsafeToAtom

  alias Sequent.Program
  alias Sequent.Reader
  alias Sequent.Reads

  @enforce_keys [:kind, :module, :name, :arity, :index, :function, :line]
  defstruct [:kind, :module, :name, :arity, :index, :function, :line, :text]

  @type kind ::
          :requires
          | :ensures
          | :raises
          | :example
          | :trusted
          | :law
          | :law_requires
          | :law_uses
          | :law_tactics

  @typedoc """
  Something that was written. `name` and `arity` are those of the function or the law, `function` is where its expression is
  kept, and `text` is that expression as source.
  """
  @type t :: %__MODULE__{
          kind: kind(),
          module: module(),
          name: atom(),
          arity: arity(),
          index: non_neg_integer(),
          function: Program.function_id(),
          line: non_neg_integer(),
          text: String.t() | nil
        }

  @prefix "sequent "
  @options :"sequent options"

  # -- Finding them again ------------------------------------------------------------------------

  @doc "Was this function made here? Such functions are not part of the program."
  @spec kept?(atom()) :: boolean()
  def kept?(name), do: name |> Atom.to_string() |> String.starts_with?(@prefix)

  @doc "The options of `use Sequent` in a module, or `nil` when it does not say so."
  @spec options(Program.t(), module()) :: keyword() | nil
  def options(program, module) do
    case Program.clauses(program, {:new, module, @options, 0}) do
      [{_, [], [], {:__block__, _, [options]}}] -> options
      nil -> nil
    end
  end

  @doc "Does a module that was read say `use Sequent`?"
  @spec written?(Reader.t()) :: boolean()
  def written?(read), do: is_map_key(read.clauses, {@options, 0})

  @doc "Does a module that was read have a `@requires`?"
  @spec requires?(Reader.t()) :: boolean()
  def requires?(read) do
    read.clauses
    |> Map.keys()
    |> Enum.any?(fn {name, _} ->
      name |> Atom.to_string() |> String.starts_with?(@prefix <> "requires ")
    end)
  end

  @doc "All contracts and laws of a module, in the order in which they were written."
  @spec all(Program.t(), module()) :: [t()]
  def all(program, module) do
    found =
      for {name, arity} <- Program.written(program, module), name != @options do
        [{meta, _, _, _} | _] = Program.clauses(program, {:new, module, name, arity})
        contract = parse(module, {name, arity}, meta[:line] || 0)
        %{contract | text: Program.text(program, module, {name, arity})}
      end

    Enum.sort_by(found, &{&1.line, &1.kind, &1.index})
  end

  @doc """
  The contracts of one kind that a function has.

  While two versions are compared there are none. That comparison is about what the code does, and a contract does nothing.
  """
  @spec of(Program.t(), Program.function_id(), kind()) :: [t()]
  def of(%Program{versions: %{old: [_ | _]}}, _, _), do: []

  def of(program, {_, module, name, arity}, kind) do
    # What was written for other functions has no part in the answer.
    Program.note(program, :contracts, module, {name, arity})

    {by_function, _} =
      Reads.collect(fn ->
        Program.remember(program, {:contracts, module}, fn ->
          program |> all(module) |> Enum.group_by(&{&1.name, &1.arity, &1.kind})
        end)
      end)

    Map.get(by_function, {name, arity, kind}, [])
  end

  @doc "The names of the laws that a law says it uses."
  @spec uses(Program.t(), t()) :: [atom()]
  def uses(program, %{kind: :law} = law) do
    for used <- of(program, {:new, law.module, law.name, law.arity}, :law_uses),
        {_, [], [], names} <- Program.clauses(program, used.function),
        name <- last(names),
        do: name
  end

  @doc "The compiled proposals for a law. Reading a plan never calls the tactic."
  @spec tactics(Program.t(), t()) :: Sequent.Tactic.plan()
  def tactics(program, %{kind: :law} = law) do
    with [kept] <- of(program, {:new, law.module, law.name, law.arity}, :law_tactics),
         [{_, [], [], body}] <- Program.clauses(program, kept.function),
         plan = last(body),
         true <- Sequent.Tactic.valid?(plan, law.arity) do
      plan
    else
      _ -> []
    end
  end

  @doc "The exceptions that a function may raise on purpose, as its `@raises` says."
  @spec raises(Program.t(), Program.function_id()) :: [module()]
  def raises(program, function) do
    for %{function: kept} <- of(program, function, :raises),
        {_, [], [], modules} <- Program.clauses(program, kept),
        module <- last(modules),
        uniq: true,
        do: module
  end

  defp last({:__block__, _, expressions}), do: List.last(expressions)
  defp last(expression), do: expression

  @doc """
  Takes the text of an expression out of the function in which it is kept. The rest is what it means.
  """
  @spec unpack([Reader.clause()]) :: {String.t() | nil, [Reader.clause()]}
  def unpack([
        {meta, arguments, guards, {:__block__, block, [{:=, _, [{:_, _, _}, text]} | rest]}}
      ])
      when is_binary(text),
      do: {text, [{meta, arguments, guards, {:__block__, block, rest}}]}

  def unpack(clauses), do: {nil, clauses}

  @doc "The function or the law to which something belongs that is kept under this name. The options belong to none."
  @spec subject(atom()) :: Reader.name() | nil
  def subject(@options), do: nil

  def subject(kept) do
    %{name: name, arity: arity} = parse(nil, {kept, 0}, 0)
    {name, arity}
  end

  # "sequent ensures pick/2 0"
  defp parse(module, {kept, arity}, line) do
    [kind, rest] =
      kept
      |> Atom.to_string()
      |> String.replace_prefix(@prefix, "")
      |> String.split(" ", parts: 2)

    [index | name] = rest |> String.split(" ") |> Enum.reverse()

    [own_arity | name] =
      name |> Enum.reverse() |> Enum.join(" ") |> String.split("/") |> Enum.reverse()

    %__MODULE__{
      kind: String.to_existing_atom(kind),
      module: module,
      name: name |> Enum.reverse() |> Enum.join("/") |> String.to_atom(),
      arity: String.to_integer(own_arity),
      index: String.to_integer(index),
      function: {:new, module, kept, arity},
      line: line
    }
  end

  defp kept_name(kind, name, arity, index), do: :"#{@prefix}#{kind} #{name}/#{arity} #{index}"

  # -- Writing them down -------------------------------------------------------------------------

  @doc false
  @spec setup(Macro.t(), Macro.Env.t()) :: Macro.t()
  def setup(opts, env) do
    {opts, _} = Code.eval_quoted(opts, [], env)
    check_options(opts, env)

    # A second import of the same module would take the place of the first, so there is only one.
    always = [law: 2, law: 3, defghost: 1, defghost: 2]

    {attribute, imported} =
      if Keyword.get(opts, :at, true),
        do: {with_attribute(), always},
        else: {nil, [requires: 1, ensures: 1, raises: 1, example: 1, trusted: 1] ++ always}

    quote do
      unquote(attribute)
      import unquote(__MODULE__), only: unquote(imported)
      Module.put_attribute(__MODULE__, :sequent_waiting, [])
      Module.put_attribute(__MODULE__, :sequent_functions, [])
      Module.put_attribute(__MODULE__, :sequent_laws, [])
      Module.put_attribute(__MODULE__, :sequent_uses, [])
      @on_definition unquote(__MODULE__)
      @before_compile unquote(__MODULE__)
      unquote(keep(@options, [], Keyword.take(opts, [:check]), env.line))
    end
  end

  defp with_attribute do
    quote do
      import Kernel, except: [@: 1]
      import unquote(__MODULE__).Attribute
    end
  end

  defp check_options(opts, env) do
    case Keyword.keys(opts) -- [:at, :check] do
      [] ->
        :ok

      [other | _] ->
        error(
          env,
          [],
          "use Sequent does not know the option #{inspect(other)}. It knows :at and :check."
        )
    end

    if opts[:check] not in [nil, :all, :contracts],
      do:
        error(
          env,
          [],
          "the option :check of use Sequent is :all or :contracts, and not #{inspect(opts[:check])}."
        )
  end

  @doc false
  defmacro requires(expression), do: wait(:requires, [line: __CALLER__.line], expression)
  @doc false
  defmacro ensures(expression), do: wait(:ensures, [line: __CALLER__.line], expression)
  @doc false
  defmacro raises(exceptions), do: wait(:raises, [line: __CALLER__.line], exceptions)
  @doc false
  defmacro example(call), do: wait(:example, [line: __CALLER__.line], call)
  @doc false
  defmacro trusted(reason), do: wait(:trusted, [line: __CALLER__.line], reason)

  # A contract waits for the next function.
  @doc false
  @spec wait(kind(), keyword(), Macro.t()) :: Macro.t()
  def wait(kind, meta, expression) do
    entry = Macro.escape({kind, meta, expression})

    quote do
      Module.put_attribute(__MODULE__, :sequent_waiting, [
        unquote(entry) | Module.get_attribute(__MODULE__, :sequent_waiting)
      ])
    end
  end

  @doc false
  defmacro law(head, opts), do: write_law(head, opts, __CALLER__)
  @doc false
  defmacro law(head, opts, block), do: write_law(head, opts ++ block, __CALLER__)

  defp write_law(head, opts, env) do
    {name, meta, arguments} =
      case head do
        {name, meta, arguments} when is_list(arguments) -> {name, meta, arguments}
        {name, meta, _} -> {name, meta, []}
      end

    check_law(env, meta, opts)
    uses = Keyword.get(opts, :uses, [])
    {variables, types} = arguments |> Enum.map(&typed_argument(env, meta, &1)) |> Enum.unzip()
    law = %{name: name, arity: length(variables), variables: variables, types: types}
    line = meta[:line] || env.line

    kinds =
      if Keyword.has_key?(opts, :requires),
        do: [law: :do, law_requires: :requires],
        else: [law: :do]

    quote do
      unquote(__MODULE__).note_law(
        __ENV__,
        unquote(line),
        unquote({name, law.arity}),
        unquote(uses)
      )

      unquote_splicing(for {kind, option} <- kinds, do: keep_law(law, kind, opts[option], line))
      unquote(keep_tactics(law, Keyword.get(opts, :tactics, []), line, env))
      unquote(if uses != [], do: keep(kept_name(:law_uses, name, law.arity, 0), [], uses, line))
    end
  end

  defp keep_tactics(_, [], _, _), do: nil

  defp keep_tactics(law, modules, line, env) when is_list(modules) and length(modules) <= 4 do
    context = Macro.escape(%{law: law.name, arguments: Enum.map(law.variables, &elem(&1, 0))})

    plans =
      for alias <- modules do
        mod = Macro.expand(alias, env)
        unless is_atom(mod), do: error(env, [line: line], "Expected a tactic module.")
        quote do: {unquote(mod), unquote(mod).plan(unquote(context))}
      end

    name = kept_name(:law_tactics, law.name, law.arity, 0)
    head = quietly({name, [line: line], []})

    quote line: line do
      Kernel.@(
        sequent_tactics(Sequent.Tactic.collect!(unquote(plans), unquote(law.arity), __ENV__))
      )

      defp unquote(head), do: Kernel.@(sequent_tactics)
    end
  end

  defp keep_tactics(_, _, line, env),
    do: error(env, [line: line], "Expected a list of up to four tactic modules.")

  defp check_law(env, meta, opts) do
    if Keyword.keys(opts) -- [:requires, :uses, :tactics, :do] != [] or
         not Keyword.has_key?(opts, :do),
       do:
         error(
           env,
           meta,
           "a law has a body, and knows only the options :requires, :uses and :tactics."
         )

    uses = Keyword.get(opts, :uses, [])

    if not is_list(uses) or not Enum.all?(uses, &is_atom/1),
      do:
        error(
          env,
          meta,
          "`uses:` is a list with the names of other laws, as in `uses: [:adds_up]`."
        )
  end

  defp typed_argument(_, _, {:"::", _, [{name, _, context} = variable, type]})
       when is_atom(name) and is_atom(context),
       do: {variable, type}

  defp typed_argument(env, meta, other) do
    error(
      env,
      meta,
      "each argument of a law needs a name and a type, as in `x :: integer()`. This one is " <>
        "`#{Macro.to_string(other)}`."
    )
  end

  defp keep_law(law, kind, expression, line) do
    kept = kept_name(kind, law.name, law.arity, 0)

    quote line: line do
      Kernel.@(typedoc(false))
      Kernel.@(type(unquote({kept, [], []}) :: (unquote_splicing(law.types) -> boolean())))
      unquote(keep(kept, law.variables, expression, line))
    end
  end

  # Two laws with one name would be two clauses of one function, and the second would never be looked at.
  @doc false
  @spec note_law(Macro.Env.t(), non_neg_integer(), {atom(), arity()}, [atom()]) :: :ok
  def note_law(env, line, {name, arity} = law, uses) do
    laws = Module.get_attribute(env.module, :sequent_laws)

    if law in laws,
      do:
        error(
          env,
          [line: line],
          "there are two laws with the name #{name}/#{arity} in this module."
        )

    Module.put_attribute(env.module, :sequent_laws, [law | laws])
    noted = Module.get_attribute(env.module, :sequent_uses)
    Module.put_attribute(env.module, :sequent_uses, [{name, line, uses} | noted])
  end

  # A law that rested on itself, directly or through others, would prove anything.
  defp check_uses(env) do
    noted = env.module |> Module.get_attribute(:sequent_uses) |> Enum.reverse()
    names = for {name, _, _} <- noted, do: name

    for {name, line, uses} <- noted, used <- uses, used not in names do
      error(
        env,
        [line: line],
        "the law #{name} uses #{used}, and there is no law with that name in this module."
      )
    end

    for {name, line, uses} <- noted, name in reached(uses, noted, []) do
      error(env, [line: line], "the law #{name} uses itself, directly or through other laws.")
    end
  end

  defp reached([], _, seen), do: seen

  defp reached([name | rest], noted, seen) do
    if name in seen do
      reached(rest, noted, seen)
    else
      next = for {^name, _, uses} <- noted, used <- uses, do: used
      reached(next ++ rest, noted, [name | seen])
    end
  end

  @doc false
  defmacro defghost(head, do: body), do: ghost(head, do: meaning(body))
  @doc false
  defmacro defghost(head), do: ghost(head, nil)

  defp ghost(head, body), do: {:defp, [], [quietly(head) | List.wrap(body && [body])]}

  # A definition that says that it comes from a macro is not reported as unused.
  defp quietly({:when, meta, [head, guard]}), do: {:when, meta, [quietly(head), guard]}

  defp quietly({name, meta, arguments}),
    do: {name, Keyword.put(meta, :context, __MODULE__), arguments}

  defp keep(kept, variables, expression, line) do
    text = Macro.to_string(expression)

    # A name with an underscore is not reported when it is unused, but it is when it is used.
    used =
      for {name, _, _} = variable <- variables,
          not String.starts_with?(Atom.to_string(name), "_"),
          do: quote(do: _ = unquote(variable))

    head = quietly({kept, [line: line], variables})

    quote line: line do
      defp unquote(head) do
        _ = unquote(text)
        unquote_splicing(used)
        unquote(meaning(expression))
      end
    end
  end

  # `implies/2` exists only here.
  defp meaning(expression) do
    Macro.prewalk(expression, fn
      {:implies, meta, [condition, consequence]} ->
        {:case, meta,
         [condition, [do: [{:->, meta, [[true], consequence]}, {:->, meta, [[false], true]}]]]}

      other ->
        other
    end)
  end

  @doc false
  @spec __on_definition__(Macro.Env.t(), atom(), atom(), [Macro.t()], [Macro.t()], term()) :: :ok
  def __on_definition__(env, kind, name, arguments, _, body) when kind in [:def, :defp] do
    function = {name, length(arguments)}
    functions = Module.get_attribute(env.module, :sequent_functions)
    waiting = Module.get_attribute(env.module, :sequent_waiting)

    cond do
      waiting != [] and not kept?(name) ->
        Module.put_attribute(env.module, :sequent_waiting, [])
        # A head without a body gives the names, whatever the clauses say.
        entry =
          {function, Enum.reverse(waiting), if(body, do: [arguments], else: {:head, arguments})}

        Module.put_attribute(env.module, :sequent_functions, [entry | functions])

      match?([{^function, _, clauses} | _] when is_list(clauses), functions) ->
        [{_, contracts, clauses} | rest] = functions
        entry = {function, contracts, [arguments | clauses]}
        Module.put_attribute(env.module, :sequent_functions, [entry | rest])

      true ->
        :ok
    end
  end

  def __on_definition__(_, _, _, _, _, _), do: :ok

  @doc false
  defmacro __before_compile__(env) do
    with [{kind, meta, _} | _] <- Module.get_attribute(env.module, :sequent_waiting),
         do: error(env, meta, "there is no function after this @#{kind}.")

    check_uses(env)

    for {{name, arity}, contracts, clauses} <-
          env.module |> Module.get_attribute(:sequent_functions) |> Enum.reverse(),
        {kind, entries} <- Enum.group_by(contracts, &elem(&1, 0)),
        {{_, meta, expression}, index} <- Enum.with_index(entries) do
      contract = %{kind: kind, name: name, arity: arity, index: index, meta: meta}
      clauses = with {:head, arguments} <- clauses, do: [arguments]
      kept_contract(env, contract, expression, clauses)
    end
  end

  defp kept_contract(env, contract, expression, clauses) do
    kept = kept_name(contract.kind, contract.name, contract.arity, contract.index)
    line = contract.meta[:line] || env.line

    if contract.kind != :trusted, do: check_spec(env, contract)
    kept_contract(contract.kind, env, contract, expression, clauses, {kept, line})
  end

  defp kept_contract(:trusted, env, contract, reason, _, {kept, line}) do
    if not is_binary(reason),
      do: error(env, contract.meta, "@trusted needs a reason, as text.")

    keep(kept, [], reason, line)
  end

  defp kept_contract(:raises, env, contract, expression, _, {kept, line}) do
    modules = expression |> List.wrap() |> Enum.map(&Macro.expand(&1, env))

    for module <- modules, not exception?(module) do
      error(
        env,
        contract.meta,
        "@raises takes an exception or a list of them, as in `@raises ArgumentError`. " <>
          "`#{Macro.to_string(module)}` is none."
      )
    end

    keep(kept, [], modules, line)
  end

  # Only the arguments are kept. They are the input, and what the function gives for them is not said here.
  defp kept_contract(:example, env, contract, call, _, {kept, line}) do
    %{name: name, arity: arity} = contract

    case call do
      {^name, _, arguments} when is_list(arguments) and length(arguments) == arity ->
        keep(kept, [], arguments, line)

      _ ->
        error(
          env,
          contract.meta,
          "@example is a call of the function below it, with arguments for all of it: `@example #{name}(#{placeholders(arity)})`."
        )
    end
  end

  defp kept_contract(kind, env, contract, expression, clauses, {kept, line}) do
    names = names(env, contract, expression, clauses)
    result = if kind == :ensures, do: [{:result, [line: line], nil}], else: []
    keep(kept, Enum.map(names, &{&1, [line: line], nil}) ++ result, expression, line)
  end

  defp exception?(module) do
    is_atom(module) and match?({:module, _}, Code.ensure_compiled(module)) and
      function_exported?(module, :exception, 1)
  end

  defp check_spec(env, %{name: name, arity: arity} = contract) do
    specs = Module.get_attribute(env.module, :spec) || []

    unless Enum.any?(specs, fn {:spec, spec, _} -> spec_of(spec) == {name, arity} end),
      do:
        error(
          env,
          contract.meta,
          "#{name}/#{arity} has a @#{contract.kind}, so it also needs a @spec."
        )
  end

  defp spec_of({:when, _, [spec, _]}), do: spec_of(spec)
  defp spec_of({:"::", _, [head, _]}), do: spec_of(head)
  defp spec_of({name, _, arguments}) when is_list(arguments), do: {name, length(arguments)}
  defp spec_of({name, _, _}), do: {name, 0}

  # The name of each argument, from the head or from all clauses that give it one. One that has no single name is no mistake
  # as long as the contract does not mention it.
  defp names(env, contract, expression, clauses) do
    given =
      for position <- 0..(contract.arity - 1)//1,
          do: for(clause <- clauses, do: clause |> Enum.at(position) |> name_of())

    known = Enum.flat_map(given, &shared/1)
    used = used(expression) -- [:result]

    names =
      for {names, number} <- Enum.with_index(given, 1) do
        with nil <- single(shared(names)) do
          # Either some clause has this name for it, or no argument has it.
          if Enum.any?(used, &(&1 in Enum.concat(names) or &1 not in known)),
            do: no_name(env, contract, number),
            else: :"_argument #{number}"
        end
      end

    unmistakable(env, contract, names)
  end

  defp single([name]), do: name
  defp single(_), do: nil

  defp unmistakable(env, contract, names) do
    if contract.kind == :ensures and :result in names,
      do:
        error(
          env,
          contract.meta,
          "#{contract.name}/#{contract.arity} has an argument called `result`, which is the name of what it returns in an @ensures."
        )

    if names != Enum.uniq(names),
      do:
        error(
          env,
          contract.meta,
          "two arguments of #{contract.name}/#{contract.arity} have the same name. Add a head that names the arguments."
        )

    names
  end

  @spec no_name(Macro.Env.t(), map(), pos_integer()) :: no_return()
  defp no_name(env, contract, number) do
    error(
      env,
      contract.meta,
      "argument #{number} of #{contract.name}/#{contract.arity} has no single name. Add a head that names the arguments, such as `def #{contract.name}(#{placeholders(contract.arity)})`."
    )
  end

  # The variables of an expression, without those that it gives a value itself.
  defp used(expression), do: variables(expression) -- bound(expression)

  defp bound(expression) do
    {_, patterns} =
      Macro.prewalk(expression, [], fn
        {operator, _, [pattern, _]} = node, found when operator in [:=, :<-, :->] ->
          {node, [pattern | found]}

        node, found ->
          {node, found}
      end)

    variables(patterns)
  end

  defp variables(code) do
    {_, found} =
      Macro.prewalk(code, [], fn
        {name, _, context} = node, found when is_atom(name) and is_atom(context) ->
          {node, [name | found]}

        node, found ->
          {node, found}
      end)

    found |> Enum.uniq() |> Enum.reject(&(&1 in [:__MODULE__, :__ENV__, :_]))
  end

  # The names that all clauses use which name the argument at all.
  defp shared(names) do
    case Enum.reject(names, &(&1 == [])) do
      [] ->
        []

      [first | rest] ->
        Enum.filter(Enum.uniq(first), fn name -> Enum.all?(rest, &(name in &1)) end)
    end
  end

  defp placeholders(arity), do: Enum.map_join(1..arity//1, ", ", &<<?a + rem(&1 - 1, 26)>>)

  defp name_of({:\\, _, [argument, _]}), do: name_of(argument)
  defp name_of({:=, _, [left, right]}), do: name_of(left) ++ name_of(right)
  defp name_of({:_, _, context}) when is_atom(context), do: []

  defp name_of({name, _, context}) when is_atom(name) and is_atom(context),
    do: [name |> Atom.to_string() |> String.trim_leading("_") |> String.to_atom()]

  defp name_of(_), do: []

  @spec error(Macro.Env.t(), keyword(), String.t()) :: no_return()
  defp error(env, meta, message) do
    raise CompileError, file: env.file, line: meta[:line] || env.line, description: message
  end
end
