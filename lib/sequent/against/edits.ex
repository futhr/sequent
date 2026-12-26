defmodule Sequent.Against.Edits do
  @moduledoc """
  Finds the places where two versions of a function differ.

  Most edits change one expression in a function that is otherwise as it was. When that expression gives the same as before for all
  values of its variables, then so does the function, whatever stands around it. This is worth asking when the function as a
  whole is too much for a proof, or does something that nobody can know, such as reading a file.

  Both versions are walked through side by side for as long as they are built in the same way. Where they are not, the two pieces
  are handed to a function that looks for a proof, first the smallest pieces and then those around them.

  ## Why this is right

  Everything outside of the pieces is the same text, calls the same functions, and is run in the same order. The pieces
  have no effects, and give the same value or both do not return. So there is no point at which the two runs could part.
  A name that a piece gives to a value could be used further down, so a piece that does this is never replaced.
  """

  alias Sequent.Calls
  alias Sequent.Identity
  alias Sequent.Program
  alias Sequent.Purity
  alias Sequent.Reader

  @typedoc """
  Two pieces of code and the variables in them. Each variable has the same place in both lists. `arguments` says for each which argument of the
  function it is, or which of the `shared` expressions. Those stood in both pieces and are variables now. They are given as code of
  the new version, with the variables in them.
  """
  @type piece :: %{
          new: Macro.t(),
          old: Macro.t(),
          variables: %{new: [Macro.t()], old: [Macro.t()]},
          arguments: [non_neg_integer() | {:shared, non_neg_integer()} | nil],
          shared: [
            %{code: Macro.t(), variables: [Macro.t()], arguments: [non_neg_integer() | nil]}
          ]
        }

  @typedoc "Gives a proof that both pieces do the same, or `nil`. The accumulator is passed on."
  @type ask(proof, acc) :: (piece(), acc -> {proof | nil, acc})

  # So many pairs of pieces are asked about for one function.
  @most_pieces 6
  # What is only syntax: the parts are evaluated in order, and then put together.
  @plain [:{}, :%{}, :|]
  # The names inside do not reach the code around it.
  @scoped [:fn, :for, :with, :cond, :try, :receive]
  # No variable of a program has this name.
  @shared :"shared expression"
  @unused {:_, [version: :unused], nil}

  @doc """
  Is a function the same because all of its edited pieces are?

  Gives the proofs, and the edited functions that both versions call and that have to be the same as well. `nil` means that there is a piece
  without a proof.
  """
  @spec same(Program.t(), mfa(), acc, ask(proof, acc)) ::
          {%{proofs: [proof], assumed: [mfa()]} | nil, acc}
        when proof: term(), acc: term()
  def same(program, {module, name, arity}, acc, ask) do
    [new, old] =
      for side <- [:new, :old], do: Program.clauses(program, {side, module, name, arity}) || []

    walk = %{
      program: program,
      module: module,
      ask: ask,
      acc: acc,
      names: %{},
      arguments: %{},
      assumed: [],
      proofs: [],
      left: @most_pieces
    }

    {same?, walk} =
      if new != [] and length(new) == length(old),
        do: all(Enum.zip(new, old), walk, &clause/2),
        else: {false, walk}

    {if(same?, do: %{proofs: walk.proofs, assumed: Enum.uniq(walk.assumed)}), walk.acc}
  end

  # Variables are numbered in each clause anew, so nothing that is known about them reaches the next one.
  defp clause({{_, patterns, guards, body}, {_, old_patterns, old_guards, old_body}}, walk) do
    walk = %{walk | names: %{}, arguments: arguments(patterns)}

    case equal([patterns, guards], [old_patterns, old_guards], walk) do
      {true, walk} -> expression(body, old_body, walk)
      other -> other
    end
  end

  # Which variable is which argument, so that a `@spec` can say something about it.
  defp arguments(patterns) do
    for {pattern, at} <- Enum.with_index(patterns),
        variable?(pattern),
        into: %{},
        do: {Reader.variable(pattern), at}
  end

  defp all(pairs, walk, fun) do
    Enum.reduce_while(pairs, {true, walk}, fn pair, {true, walk} ->
      case fun.(pair, walk) do
        {true, walk} -> {:cont, {true, walk}}
        other -> {:halt, other}
      end
    end)
  end

  defp expressions(new, old, walk) when length(new) == length(old),
    do: new |> Enum.zip(old) |> all(walk, fn {new, old}, walk -> expression(new, old, walk) end)

  defp expressions(_, _, walk), do: {false, walk}

  # -- Side by side ------------------------------------------------------------------------------

  defp expression(new, old, walk) do
    with {false, _} <- equal(new, old, walk),
         {false, tried} <- parts(new, old, walk) do
      # What was found on the way belongs to parts that do not count.
      piece(new, old, %{walk | acc: tried.acc, left: tried.left})
    end
  end

  defp parts({:__block__, _, new}, {:__block__, _, old}, walk), do: expressions(new, old, walk)

  defp parts({:=, _, [pattern, new]}, {:=, _, [old_pattern, old]}, walk) do
    with {true, walk} <- expression(new, old, walk), do: equal(pattern, old_pattern, walk)
  end

  defp parts({:case, _, [new, [do: clauses]]}, {:case, _, [old, [do: old_clauses]]}, walk) do
    with {true, walk} <- expression(new, old, walk), do: heads(clauses, old_clauses, walk)
  end

  defp parts({:fn, _, clauses}, {:fn, _, old_clauses}, walk),
    do: heads(clauses, old_clauses, walk)

  defp parts({:cond, _, [[do: clauses]]}, {:cond, _, [[do: old_clauses]]}, walk) do
    unpacked = &for {:->, _, [[test], body]} <- &1, part <- [test, body], do: part
    expressions(unpacked.(clauses), unpacked.(old_clauses), walk)
  end

  defp parts({{:., _, [new]}, _, arguments}, {{:., _, [old]}, _, old_arguments}, walk),
    do: expressions([new | arguments], [old | old_arguments], walk)

  defp parts({_, _, arguments} = new, {_, _, old_arguments} = old, walk)
       when is_list(arguments) and is_list(old_arguments) do
    case {operator(new, :new, walk), operator(old, :old, walk)} do
      {same, same} when same != nil ->
        expressions(arguments, old_arguments, walk)

      {{:call, {_, module, name, arity}}, {:call, {_, module, name, arity}}} ->
        assumed = %{walk | assumed: [{module, name, arity} | walk.assumed]}

        if edited?(walk, {module, name, arity}),
          do: expressions(arguments, old_arguments, assumed),
          else: {false, walk}

      _ ->
        {false, walk}
    end
  end

  defp parts({a, b}, {old_a, old_b}, walk), do: expressions([a, b], [old_a, old_b], walk)
  defp parts(new, old, walk) when is_list(new) and is_list(old), do: expressions(new, old, walk)
  defp parts(_, _, walk), do: {false, walk}

  defp heads(new, old, walk) when length(new) == length(old) do
    new
    |> Enum.zip(old)
    |> all(walk, fn {{:->, _, [head, body]}, {:->, _, [old_head, old_body]}}, walk ->
      with {true, walk} <- equal(head, old_head, walk), do: expression(body, old_body, walk)
    end)
  end

  defp heads(_, _, walk), do: {false, walk}

  # What a node does with its parts: a function that is called, or plain syntax. `nil` for everything that is not looked into.
  defp operator({{:., _, [module, name]}, _, arguments}, side, walk)
       when is_atom(module) and is_atom(name) do
    if Program.absent?(walk.program, {side, module, name, length(arguments)}),
      do: {:absent, module, name, length(arguments)},
      else: called(walk, side, module, name, length(arguments))
  end

  defp operator({name, _, arguments}, side, %{module: module} = walk) when is_atom(name) do
    cond do
      Program.defined?(walk.program, {side, module, name, length(arguments)}) ->
        called(walk, side, module, name, length(arguments))

      name in @plain ->
        name

      true ->
        nil
    end
  end

  defp operator(_, _, _), do: nil

  defp called(walk, side, module, name, arity) do
    function = {Program.side_of(walk.program, side, module), module, name, arity}
    identity = Identity.of(walk.program, function)

    if elem(function, 0) == side and not Identity.shared?(walk.program, identity) and
         Program.two_versions?(walk.program, module),
       do: {:call, function},
       else: {:same, identity}
  end

  # An edited function that is in both versions. Whether it is the same is asked about it, and the answer leans on that.
  defp edited?(walk, {module, name, arity}),
    do: Enum.all?([:new, :old], &Program.defined?(walk.program, {&1, module, name, arity}))

  # -- The same text -----------------------------------------------------------------------------

  # Every variable has one partner in the other version. Pairs that are new here were bound at the same place.
  defp equal(new, old, walk) do
    {text, calls, variables} = read(walk, :new, new)
    {old_text, old_calls, old_variables} = read(walk, :old, old)

    with true <- text === old_text,
         {:ok, assumed} <- same_calls(walk, calls, old_calls),
         {:ok, names} <- partners(walk.names, Enum.zip(variables, old_variables)) do
      {true, %{walk | names: names, assumed: assumed ++ walk.assumed}}
    else
      _ -> {false, walk}
    end
  end

  defp read(walk, side, code),
    do: Identity.read(walk.program, side, walk.module, code, fn _ -> true end)

  defp same_calls(walk, new, old) do
    new
    |> Enum.zip(old)
    |> Enum.reduce_while({:ok, []}, fn {{_, module, name, arity} = new, old}, {:ok, assumed} ->
      cond do
        Identity.of(walk.program, new) == Identity.of(walk.program, old) ->
          {:cont, {:ok, assumed}}

        match?({_, ^module, ^name, ^arity}, old) and edited?(walk, {module, name, arity}) ->
          {:cont, {:ok, [{module, name, arity} | assumed]}}

        true ->
          {:halt, :error}
      end
    end)
  end

  defp partners(names, pairs) do
    taken = Map.new(names, fn {old, new} -> {new, old} end)

    Enum.reduce_while(pairs, {names, taken}, fn {new, old}, {names, taken} ->
      case {names, taken} do
        {%{^old => ^new}, _} -> {:cont, {names, taken}}
        {%{^old => _}, _} -> {:halt, :error}
        {_, %{^new => _}} -> {:halt, :error}
        _ -> {:cont, {Map.put(names, old, new), Map.put(taken, new, old)}}
      end
    end)
    |> case do
      :error -> :error
      {names, _} -> {:ok, names}
    end
  end

  # -- Pieces that differ ------------------------------------------------------------------------

  defp piece(_, _, %{left: 0} = walk), do: {false, walk}

  defp piece(new, old, walk) do
    if replaceable?(walk, :new, new) and replaceable?(walk, :old, old) do
      [abstract(new, old, walk), {new, old, []}]
      |> Enum.uniq()
      |> Enum.reduce_while({false, walk}, fn {new, old, shared}, {_, walk} ->
        {proof, acc} = walk.ask.(described(new, old, shared, walk), walk.acc)
        walk = %{walk | acc: acc, left: walk.left - 1}

        cond do
          proof != nil -> {:halt, {true, %{walk | proofs: [proof | walk.proofs]}}}
          walk.left == 0 -> {:halt, {false, walk}}
          true -> {:cont, {false, walk}}
        end
      end)
    else
      {false, walk}
    end
  end

  defp replaceable?(walk, side, code),
    do:
      not match?({:|, _, _}, code) and not names?(code) and
        Purity.pure_code?(walk.program, side, walk.module, code)

  # Does the code give a name to something that code further down could use?
  defp names?({:=, _, _}), do: true
  defp names?({:case, _, [value, _]}), do: names?(value)
  defp names?({name, _, _}) when name in @scoped, do: false
  defp names?({name, _, arguments}), do: names?(name) or names?(arguments)
  defp names?({left, right}), do: names?(left) or names?(right)
  defp names?(list) when is_list(list), do: Enum.any?(list, &names?/1)
  defp names?(_), do: false

  # Each variable goes by its name in the new version. What has none was bound inside of the piece.
  defp described(new, old, shared, walk) do
    known = Map.new(walk.names, fn {old, new} -> {new, old} end)
    own = named(new, Map.new(known, fn {new, _} -> {new, new} end))
    theirs = named(old, walk.names)
    keys = Enum.uniq(Enum.map(own ++ theirs, &elem(&1, 0)))

    %{
      new: new,
      old: old,
      variables: %{new: nodes(keys, own), old: nodes(keys, theirs)},
      arguments: Enum.map(keys, &argument(&1, walk)),
      shared: for(code <- shared, do: shared(code, known, walk))
    }
  end

  defp named(code, names) do
    for {key, node} <- variables(code),
        name = if(shared?(key), do: key, else: names[key]),
        do: {name, node}
  end

  defp nodes(keys, named) do
    named = Map.new(named)
    Enum.map(keys, &Map.get(named, &1, @unused))
  end

  defp argument({@shared, number}, _), do: {:shared, number}
  defp argument(key, walk), do: walk.arguments[key]

  defp shared(code, known, walk) do
    own = for {key, node} <- variables(code), is_map_key(known, key), do: {key, node}

    %{
      code: code,
      variables: Enum.map(own, &elem(&1, 1)),
      arguments: Enum.map(own, fn {key, _} -> walk.arguments[key] end)
    }
  end

  defp shared?({name, _}), do: name == @shared

  # All variables with one place where each of them stands, in order.
  defp variables(code) do
    {_, found} =
      Macro.prewalk(code, [], fn node, found ->
        {node, if(variable?(node), do: [{Reader.variable(node), node} | found], else: found)}
      end)

    found |> Enum.reverse() |> Enum.uniq_by(&elem(&1, 0))
  end

  defp variable?({name, _, context}), do: is_atom(name) and is_atom(context)
  defp variable?(_), do: false

  # -- What both pieces share --------------------------------------------------------------------

  # `Enum.sort(list)` in both pieces is one value, and it does not matter which. Only calls count that are made in any case. Otherwise one
  # piece could return where the other one waits for a call that does not.
  defp abstract(new, old, walk) do
    {new, old, shared} =
      Enum.reduce(certain(new), {new, old, []}, fn call, {new, old, shared} ->
        partner = Enum.find(certain(old), &same_call?(call, &1, walk))

        if partner && contains?(new, call) && contains?(old, partner) do
          name = {@shared, [version: length(shared)], nil}
          {replace(new, call, name), replace(old, partner, name), [call | shared]}
        else
          {new, old, shared}
        end
      end)

    {new, old, Enum.reverse(shared)}
  end

  defp same_call?(new, old, walk),
    do: match?({true, %{assumed: []}}, equal(new, old, %{walk | assumed: []}))

  # The calls below the outermost one that are always made, outer ones first.
  defp certain(code),
    do: code |> inside() |> Enum.flat_map(&[&1 | certain(&1)]) |> Enum.filter(&call?/1)

  defp inside({{:., _, [:erlang, name]}, _, [first, _]}) when name in [:andalso, :orelse],
    do: [first]

  defp inside({{:., _, [module, name]}, _, arguments}) when is_atom(module) and is_atom(name),
    do: arguments

  # `then(value, fn x -> ... end)`: the value is there before the function is called.
  defp inside({{:., _, [{form, _, _}]}, _, arguments}) when form in [:fn, :&], do: arguments

  defp inside({name, _, arguments}) when is_atom(name) and is_list(arguments),
    do: if(Macro.special_form?(name, length(arguments)) and name != :{}, do: [], else: arguments)

  defp inside({left, right}), do: [left, right]
  defp inside(list) when is_list(list), do: list
  defp inside(_), do: []

  defp call?({{:., _, [module, name]}, _, _}), do: is_atom(module) and is_atom(name)

  defp call?({{:., _, [{form, _, _}]}, _, _}), do: form in [:fn, :&]

  defp call?({name, _, arguments}) when is_atom(name) and is_list(arguments),
    do: not Macro.special_form?(name, length(arguments))

  defp call?(_), do: false

  defp contains?(code, part), do: replace(code, part, :gone) != code

  # Positions are part of the code, so this is one place.
  defp replace(code, part, by) do
    Macro.prewalk(code, fn
      ^part -> by
      node -> node
    end)
  end

  @doc "Do the functions that a piece of code calls lead to one for which `loop?` holds?"
  @spec leads_to?(Program.t(), Program.side(), module(), Macro.t(), (Program.function_id() ->
                                                                       boolean())) ::
          boolean()
  def leads_to?(program, side, module, code, loop?) do
    program
    |> Calls.in_code(side, module, code)
    |> Enum.any?(fn
      {module, name, arity} ->
        function = {Program.side_of(program, side, module), module, name, arity}
        program |> Calls.reachable(function) |> Enum.any?(loop?)

      _ ->
        false
    end)
  end
end
