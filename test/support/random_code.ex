defmodule Sequent.Test.RandomCode do
  @moduledoc """
  Writes random functions, each of which claims something about its two arguments.

  A claim holds when the function returns `true`. Most compare an expression with a copy of it that was changed in one to three
  places. The changes are those that people make: operands change places, an `if` becomes a `case`, a loop becomes a
  comprehension, a part moves into a helper, `==` becomes `===`. Some keep the meaning, some do not, and some do so only for
  integers. So many claims are true, and those that are false are nearly true.

  The same seed gives the same code.
  """

  # This writes code. The branches are the rows of a table, the names are for modules that nobody has yet, and
  # `unquote(a) and unquote(a)` puts two different things together.
  # credo:disable-for-this-file Credo.Check.Refactor.CyclomaticComplexity
  # credo:disable-for-this-file Credo.Check.Warning.UnsafeToAtom
  # credo:disable-for-this-file Credo.Check.Warning.OperationOnSameValues
  # credo:disable-for-this-file Credo.Check.Warning.BoolOperationOnSameValues
  # credo:disable-for-this-file Credo.Check.Warning.ExpensiveEmptyEnumCheck
  # credo:disable-for-this-file Credo.Check.Readability.WithSingleClause

  @typedoc "What a claim takes for granted about an argument."
  @type kind :: :int | :num | :bool | :list | :tuple | :map | :text | :any

  @doc "The code of a module with the functions `law_1/2` to `law_n/2`."
  @spec module(module(), integer(), pos_integer()) :: Macro.t()
  def module(name, seed, count) do
    :rand.seed(:exsss, {seed, 1, 1})
    Process.put(__MODULE__, %{next: 0, helpers: []})
    laws = for number <- 1..count, do: law(:"law_#{number}")
    %{helpers: helpers} = Process.delete(__MODULE__)
    {:defmodule, [context: Elixir], [name, [do: {:__block__, [], laws ++ helpers}]]}
  end

  @doc """
  The code of a module with `count` laws about functions that call themselves.

  Each law is about the pair `one_N/2` and `other_N/2`. The second is a changed copy of the first. A law says that both give the same,
  or something random about them.
  """
  @spec loops(module(), integer(), pos_integer()) :: Macro.t()
  def loops(name, seed, count) do
    :rand.seed(:exsss, {seed, 2, 2})
    Process.put(__MODULE__, %{next: 0, helpers: []})
    code = Enum.flat_map(1..count, &loop/1)
    %{helpers: helpers} = Process.delete(__MODULE__)
    body = [quote(do: use(Sequent)) | code ++ helpers]
    {:defmodule, [context: Elixir], [name, [do: {:__block__, [], body}]]}
  end

  defp loop(number) do
    [x, y, h, t, r] = for name <- [:x, :y, :h, :t, :r], do: Macro.var(name, nil)
    kind = pick([:int, :int, :bool, :list])
    shape = pick([:list, :list, :collect, :down])
    outer = [{:int, y}]

    # `r` is what the rest gives, or what was collected so far.
    step = [{:int, h}, {kind, r}] ++ if(uniform(2) == 1, do: outer, else: [])
    last = expr(kind, 1, if(shape == :collect, do: [{kind, r}], else: outer))
    more = using(r, fn -> expr(kind, 2, step) end, 6)

    [last2, more2] =
      case uniform(3) do
        1 -> [last, vary(vary(more, step), step)]
        2 -> [last, vary(more, step)]
        3 -> [vary(last, outer), more]
      end

    names = {:"one_#{number}", :"other_#{number}"}
    {one, other} = names
    types = {shape, kind}
    call = fn name -> {name, [], [x, y]} end

    claim =
      if uniform(4) == 1,
        do: expr(:bool, 2, [{kind, call.(one)}, {kind, call.(other)}, {:int, y}]),
        else:
          {pick([:==, :===]), [context: Elixir, imports: [{2, Kernel}]],
           [call.(one), call.(other)]}

    input = if shape == :down, do: quote(do: non_neg_integer()), else: quote(do: [integer()])

    law =
      quote do
        law unquote(
              {:"law_#{number}", [],
               [{:"::", [], [x, input]}, {:"::", [], [y, quote(do: integer())]}]}
            ) do
          unquote(claim)
        end
      end

    functions =
      for {name, last, more} <- [{one, last, more}, {other, last2, more2}],
          part <- looping(name, types, {last, more}, {h, t, r, y}),
          do: part

    Enum.concat(functions, [law])
  end

  @doc """
  The code of a module with `count` functions that have a `@requires`, and as many that call them.

  `part_N/2` often does something wrong when its condition does not hold: it raises, or it returns what its `@spec` excludes.
  `call_N/2` calls it in a branch where the condition is known, in one where it is not, or in both. With `checked: true` a call
  that breaks the condition throws `:broken`. That is how a run can tell.
  """
  @spec contracts(module(), integer(), pos_integer(), keyword()) :: Macro.t()
  def contracts(name, seed, count, opts \\ []) do
    :rand.seed(:exsss, {seed, 3, 3})
    Process.put(__MODULE__, %{next: 0, helpers: []})
    code = Enum.flat_map(1..count, &contract(&1, Keyword.get(opts, :checked, false)))
    %{helpers: helpers} = Process.delete(__MODULE__)
    body = [quote(do: use(Sequent)) | code ++ helpers]
    {:defmodule, [context: Elixir], [name, [do: {:__block__, [], body}]]}
  end

  defp contract(number, checked?) do
    [x, y] = for name <- [:x, :y], do: Macro.var(name, nil)

    [input, kind, result] = [
      pick([:int, :list, :list]),
      pick([:int, :bool, :list]),
      pick([:int, :bool, :list])
    ]

    condition = condition(input)
    {part, call} = {:"part_#{number}", :"call_#{number}"}
    env = [{input, x}, {:int, y}]

    same = {part, [], [x, y]}
    other = {part, [], pick([[x, y], [x, quote(do: unquote(y) + 1)], [expr(input, 1, env), y]])}
    calls = [{kind, same}, {kind, other} | env]

    here =
      pick([condition.(x, y), condition.(x, y), condition.(x, y), vary(condition.(x, y), env)])

    part_of(part, {input, kind}, condition, checked?) ++
      required(uniform(4) == 1, condition.(x, y)) ++
      specified(call, input, result, [
        quote(
          do:
            def(unquote(call)(unquote(x), unquote(y)),
              do: unquote(caller({here, same, kind}, result, calls))
            )
        )
      ])
  end

  defp required(false, _), do: []
  defp required(true, condition), do: [quote(do: @requires(unquote(condition)))]

  defp condition(:int) do
    pick([
      &quote(do: unquote(&1) > 0 or unquote(&2) == 100),
      &quote(do: unquote(&1) >= 0 and unquote(&2) != 100),
      &quote(do: unquote(&1) != unquote(&2)),
      &quote(do: unquote(&1) > unquote(&2))
    ])
  end

  defp condition(:list) do
    pick([
      &quote(do: unquote(&1) != [] and unquote(&2) != 100),
      &quote(do: unquote(&1) != [] or unquote(&2) == 100),
      &quote(do: length(unquote(&1)) > 1 and unquote(&2) != 100),
      &quote(do: unquote(&2) > 0 and unquote(&1) != [0])
    ])
  end

  # What it does with nothing left is often wrong, and the condition often excludes that.
  defp part_of(name, {input, kind}, condition, checked?) do
    [x, y] = for name <- [:x, :y], do: Macro.var(name, nil)
    inside = if checked?, do: :"#{name}_unchecked", else: name
    wrong = pick([:none, "none", quote(do: raise("none")), expr(kind, 1, [{:int, y}])])
    shape = if uniform(3) == 1, do: :plain, else: input
    clauses = steps(shape, {inside, name}, {input, kind}, {condition, wrong})
    contract = required(true, condition.(x, y))

    if checked? do
      check =
        quote do
          if unquote(condition.(x, y)),
            do: unquote(inside)(unquote(x), unquote(y)),
            else: throw(:broken)
        end

      whole = quote(do: def(unquote(name)(unquote(x), unquote(y)), do: unquote(check)))
      contract ++ specified(name, input, kind, [whole]) ++ clauses
    else
      head = quote(do: def(unquote(name)(unquote(x), unquote(y))))
      contract ++ specified(name, input, kind, [head | clauses])
    end
  end

  # `inside` is the function that does the work, and `name` the one that it calls again.
  defp steps(:plain, {inside, _}, {input, kind}, {condition, wrong}) do
    [x, y] = for name <- [:x, :y], do: Macro.var(name, nil)
    good = expr(kind, 2, [{input, x}, {:int, y}])

    [
      quote do
        def unquote(inside)(unquote(x), unquote(y)),
          do: if(unquote(condition.(x, y)), do: unquote(good), else: unquote(wrong))
      end
    ]
  end

  defp steps(:list, {inside, name}, {_, kind}, {condition, wrong}) do
    [y, h, t] = for name <- [:y, :h, :t], do: Macro.var(name, nil)
    good = expr(kind, 1, [{:int, h}, {:int, y}])

    [
      quote(do: def(unquote(inside)([], unquote(y)), do: unquote(wrong))),
      quote do
        def unquote(inside)([unquote(h) | unquote(t)], unquote(y)) do
          if unquote(condition.(t, y)),
            do: unquote(name)(unquote(t), unquote(y)),
            else: unquote(good)
        end
      end
    ]
  end

  defp steps(:int, {inside, name}, {_, kind}, {condition, wrong}) do
    [x, y] = for name <- [:x, :y], do: Macro.var(name, nil)
    good = expr(kind, 1, [{:int, x}, {:int, y}])
    less = quote(do: unquote(x) - 1)

    [
      quote do
        def unquote(inside)(unquote(x), unquote(y)) when unquote(x) <= 0, do: unquote(wrong)
      end,
      quote do
        def unquote(inside)(unquote(x), unquote(y)) do
          if unquote(condition.(less, y)),
            do: unquote(name)(unquote(less), unquote(y)),
            else: unquote(good)
        end
      end
    ]
  end

  defp specified(name, input, kind, clauses) do
    [input, kind] =
      for kind <- [input, kind] do
        case kind do
          :int -> quote(do: integer())
          :bool -> quote(do: boolean())
          :list -> quote(do: [integer()])
        end
      end

    [quote(do: @spec(unquote(name)(unquote(input), integer()) :: unquote(kind))) | clauses]
  end

  defp caller({here, same, kind}, result, calls) do
    case uniform(5) do
      1 ->
        expr(result, 2, calls)

      2 ->
        quote(
          do:
            if(unquote(here), do: unquote(expr(result, 2, calls)), else: unquote(literal(result)))
        )

      3 ->
        quote(
          do:
            if(unquote(here),
              do: unquote(expr(result, 1, calls)),
              else: unquote(expr(result, 1, calls))
            )
        )

      _ ->
        found = variable()
        calls = [{kind, found}, {kind, found} | calls]

        quote do
          unquote(found) = if unquote(here), do: unquote(same), else: unquote(literal(kind))

          if unquote(here),
            do: unquote(expr(result, 1, calls)),
            else: unquote(expr(result, 1, calls))
        end
    end
  end

  # A step that does not look at the rest is hardly a loop.
  defp using(variable, write, tries) do
    code = write.()
    {_, found?} = Macro.prewalk(code, false, &{&1, &2 or &1 == variable})
    if found? or tries == 0, do: code, else: using(variable, write, tries - 1)
  end

  # Down a list, down a list with something collected on the way, and down to zero.
  defp looping(name, {:list, kind}, {last, more}, {h, t, r, y}) do
    with_spec(name, quote(do: [integer()]), kind, [
      quote(do: def(unquote(name)([], unquote(y)), do: unquote(last))),
      quote do
        def unquote(name)([unquote(h) | unquote(t)], unquote(y)) do
          unquote(r) = unquote(name)(unquote(t), unquote(y))
          unquote(more)
        end
      end
    ])
  end

  defp looping(name, {:collect, kind}, {last, more}, {h, t, r, y}) do
    inner = :"#{name}_from"

    [
      quote(
        do:
          def(unquote(name)(x, unquote(y)),
            do: unquote(inner)(x, unquote(y), unquote(literal(kind)))
          )
      )
    ] ++
      [
        quote(do: defp(unquote(inner)([], unquote(y), unquote(r)), do: unquote(last))),
        quote do
          defp unquote(inner)([unquote(h) | unquote(t)], unquote(y), unquote(r)),
            do: unquote(inner)(unquote(t), unquote(y), unquote(more))
        end
      ]
  end

  defp looping(name, {:down, kind}, {last, more}, {h, _, r, y}) do
    with_spec(name, quote(do: non_neg_integer()), kind, [
      quote(do: def(unquote(name)(0, unquote(y)), do: unquote(last))),
      quote do
        def unquote(name)(unquote(h), unquote(y)) when unquote(h) > 0 do
          unquote(r) = unquote(name)(unquote(h) - 1, unquote(y))
          unquote(more)
        end
      end
    ])
  end

  # Some of these specs are wrong, because the code can do more than its kind says.
  defp with_spec(name, input, kind, clauses) do
    result =
      case kind do
        :int -> quote(do: integer())
        :bool -> quote(do: boolean())
        :list -> quote(do: list())
      end

    if uniform(3) == 1,
      do: clauses,
      else: [
        quote(do: @spec(unquote(name)(unquote(input), integer()) :: unquote(result))) | clauses
      ]
  end

  @arguments [:int, :int, :num, :bool, :list, :list, :tuple, :map, :text, :any, :any]

  defp law(name) do
    [x, y] = [Macro.var(:x, nil), Macro.var(:y, nil)]
    env = [{pick(@arguments), x}, {pick(@arguments), y}]
    given = Enum.map(env, &given/1)

    claim =
      case uniform(10) do
        n when n <= 7 -> same(env)
        n when n <= 9 -> expr(:bool, 3, env)
        _ -> {:__block__, [], [{:=, [], [Macro.var(:_, nil), expr(:any, 3, env)]}, true]}
      end

    quote do
      def unquote(name)(unquote(x), unquote(y)) do
        if unquote(Enum.at(given, 0)) and unquote(Enum.at(given, 1)),
          do: unquote(claim),
          else: true
      end
    end
  end

  defp same(env) do
    one = expr(pick([:int, :num, :bool, :list, :tuple, :map, :text, :any]), 3, env)
    other = Enum.reduce(1..uniform(3), one, fn _, code -> vary(code, env) end)
    # A change of a change can undo the first.
    other = if other == one, do: vary(one, env), else: other
    operator = pick([:==, :===, :===])
    {operator, [context: Elixir, imports: [{2, Kernel}]], [one, other]}
  end

  defp given({:any, _}), do: true
  defp given({:int, v}), do: quote(do: is_integer(unquote(v)))
  defp given({:num, v}), do: quote(do: is_number(unquote(v)))
  defp given({:bool, v}), do: quote(do: is_boolean(unquote(v)))
  defp given({:list, v}), do: quote(do: is_list(unquote(v)))
  defp given({:tuple, v}), do: quote(do: is_tuple(unquote(v)))
  defp given({:map, v}), do: quote(do: is_map(unquote(v)))
  defp given({:text, v}), do: quote(do: is_binary(unquote(v)))

  # -- Expressions -------------------------------------------------------------------------------

  defp expr(:any, depth, env),
    do: expr(pick([:int, :num, :bool, :list, :tuple, :map, :text, :atom, :mixed]), depth, env)

  defp expr(kind, depth, env) do
    known = for {^kind, variable} <- env, do: variable
    known = known ++ if(uniform(8) == 1, do: Enum.map(env, &elem(&1, 1)), else: [])

    cond do
      known != [] and uniform(3) == 1 -> pick(known)
      depth == 0 -> if(known == [], do: literal(kind), else: pick([literal(kind) | known]))
      uniform(5) == 1 -> shaped(kind, depth - 1, env)
      true -> made(kind, depth - 1, env)
    end
  end

  defp literal(:int), do: pick([0, 0, 1, 1, 2, 3, minus(1), minus(2), 7, 256])
  defp literal(:num), do: pick([0, 1, 2, minus(1), 0.0, minus(0.0), 1.0, 0.1, 2.5])
  defp literal(:bool), do: pick([true, false])
  defp literal(:list), do: pick([[], [], [1], [1, 2], [nil], [:a, :a], [1.0]])

  defp literal(:tuple),
    do: pick([{:{}, [], []}, {:ok, 1}, {:{}, [], [1]}, {:{}, [], [1, 2, 3]}, {:error, :a}])

  defp literal(:map),
    do: {:%{}, [], pick([[], [a: 1], [a: nil], [{1, 2}], [{1.0, 2}], [a: 1, b: 2]])}

  defp literal(:text), do: pick(["", "a", "ab", "é", "1"])
  defp literal(:atom), do: pick([nil, true, false, :a, :b, :ok])
  defp literal(:mixed), do: literal(pick([:int, :num, :bool, :list, :tuple, :map, :text, :atom]))

  # As the parser writes it. A plain `-2` becomes `--2` when it is negated.
  defp minus(number), do: {:-, [], [number]}

  # Forms that can stand anywhere.
  defp shaped(kind, d, env) do
    case uniform(8) do
      1 ->
        quote do:
                if(unquote(expr(:bool, d, env)),
                  do: unquote(expr(kind, d, env)),
                  else: unquote(expr(kind, d, env))
                )

      n when n in [2, 3] ->
        cases(expr(:any, d, env), kind, d, env)

      4 ->
        quote do
          cond do
            unquote(expr(:bool, d, env)) -> unquote(expr(kind, d, env))
            unquote(expr(:bool, d, env)) -> unquote(expr(kind, d, env))
            true -> unquote(expr(kind, d, env))
          end
        end

      5 ->
        inner = pick([:int, :list, :any])
        v = variable()
        code = expr(inner, d, env)

        quote do
          unquote(v) = unquote(code)
          unquote(expr(kind, d, [{inner, v} | env]))
        end

      6 ->
        v = variable()

        quote do
          with {:ok, unquote(v)} <- unquote(expr(pick([:tuple, :any]), d, env)),
               do: unquote(expr(kind, d, [{:any, v} | env])),
               else: (_ -> unquote(expr(kind, d, env)))
        end

      7 ->
        quote do
          try do
            unquote(expr(kind, d, env))
          rescue
            _ -> unquote(expr(kind, d, env))
          end
        end

      8 ->
        helper(expr(kind, d, [{:any, Macro.var(:p, nil)}, {:any, Macro.var(:q, nil)}]), [
          expr(:any, d, env),
          expr(:any, d, env)
        ])
    end
  end

  defp cases(subject, kind, d, env) do
    clauses =
      for _ <- 1..uniform(3) do
        {pattern, bound} = pattern(2, env)
        env = bound ++ env

        head =
          if bound != [] and uniform(3) == 1,
            do: {:when, [], [pattern, guard(elem(pick(bound), 1))]},
            else: pattern

        {:->, [], [[head], expr(kind, d, env)]}
      end

    last = {:->, [], [[Macro.var(:_, nil)], expr(kind, d, env)]}
    {:case, [], [subject, [do: clauses ++ if(uniform(6) == 1, do: [], else: [last])]]}
  end

  defp guard(v) do
    pick([
      quote(do: is_integer(unquote(v))),
      quote(do: is_list(unquote(v))),
      quote(do: unquote(v) > 0),
      quote(do: unquote(v) == 1),
      quote(do: is_nil(unquote(v))),
      quote(do: length(unquote(v)) > 1),
      quote(do: hd(unquote(v)) == 1 or is_atom(unquote(v)))
    ])
  end

  defp pattern(0, _), do: named(:any)

  defp pattern(depth, env) do
    case uniform(9) do
      1 -> {literal(pick([:int, :atom, :text])), []}
      2 -> named(:any)
      3 -> pair(depth, env, fn a, b -> {a, b} end)
      4 -> pair(depth, env, fn a, b -> [{:|, [], [a, b]}] end)
      5 -> {[], []}
      6 -> pair(depth, env, fn a, _ -> {:%{}, [], [a: a]} end)
      7 -> pair(depth, env, fn a, _ -> {:ok, a} end)
      8 -> {{:^, [], [env |> pick() |> elem(1)]}, []}
      9 -> pair(depth, env, fn a, b -> [a, b] end)
    end
  end

  # Only what is really in the pattern is bound.
  defp pair(depth, env, build) do
    {a, bound_a} = pattern(depth - 1, env)
    {b, bound_b} = pattern(depth - 1, env)
    code = build.(a, b)
    {_, used} = Macro.prewalk(code, [], fn node, used -> {node, [node | used]} end)
    {code, Enum.filter(bound_a ++ bound_b, fn {_, v} -> v in used end)}
  end

  defp named(kind) do
    v = variable()
    {v, [{kind, v}]}
  end

  defp made(:int, d, env) do
    case uniform(22) do
      n when n <= 3 -> quote do: unquote(expr(:int, d, env)) + unquote(expr(:int, d, env))
      n when n <= 5 -> quote do: unquote(expr(:int, d, env)) - unquote(expr(:int, d, env))
      6 -> quote do: unquote(expr(:int, d, env)) * unquote(expr(:int, d, env))
      7 -> quote do: div(unquote(expr(:int, d, env)), unquote(expr(:int, d, env)))
      8 -> quote do: rem(unquote(expr(:int, d, env)), unquote(expr(:int, d, env)))
      9 -> quote do: abs(unquote(expr(:int, d, env)))
      10 -> quote do: -unquote(expr(:int, d, env))
      n when n <= 12 -> quote do: length(unquote(expr(:list, d, env)))
      13 -> quote do: Enum.count(unquote(expr(:list, d, env)))
      14 -> quote do: Enum.sum(unquote(expr(:list, d, env)))
      15 -> quote do: max(unquote(expr(:int, d, env)), unquote(expr(:int, d, env)))
      16 -> quote do: min(unquote(expr(:int, d, env)), unquote(expr(:num, d, env)))
      17 -> quote do: map_size(unquote(expr(:map, d, env)))
      18 -> quote do: byte_size(unquote(expr(:text, d, env)))
      19 -> quote do: tuple_size(unquote(expr(:tuple, d, env)))
      20 -> quote do: hd(unquote(expr(:list, d, env)))
      21 -> quote do: Bitwise.band(unquote(expr(:int, d, env)), unquote(pick([minus(1), 0, 1])))
      22 -> quote do: Bitwise.bor(unquote(pick([minus(1), 0, 1])), unquote(expr(:int, d, env)))
    end
  end

  defp made(:num, d, env) do
    case uniform(6) do
      1 -> quote do: unquote(expr(:num, d, env)) + unquote(expr(:num, d, env))
      2 -> quote do: unquote(expr(:num, d, env)) - unquote(expr(:num, d, env))
      3 -> quote do: unquote(expr(:num, d, env)) * unquote(expr(:num, d, env))
      4 -> quote do: unquote(expr(:num, d, env)) / unquote(expr(:num, d, env))
      5 -> quote do: max(unquote(expr(:num, d, env)), unquote(expr(:num, d, env)))
      6 -> expr(:int, d, env)
    end
  end

  defp made(:bool, d, env) do
    kind = pick([:int, :num, :any, :any, :list])

    case uniform(18) do
      n when n <= 2 -> quote do: unquote(expr(kind, d, env)) == unquote(expr(kind, d, env))
      n when n <= 4 -> quote do: unquote(expr(kind, d, env)) === unquote(expr(kind, d, env))
      5 -> quote do: unquote(expr(kind, d, env)) != unquote(expr(kind, d, env))
      6 -> quote do: unquote(expr(kind, d, env)) < unquote(expr(kind, d, env))
      7 -> quote do: unquote(expr(kind, d, env)) >= unquote(expr(kind, d, env))
      8 -> quote do: unquote(expr(:bool, d, env)) and unquote(expr(:bool, d, env))
      9 -> quote do: unquote(expr(:bool, d, env)) or unquote(expr(:bool, d, env))
      10 -> quote do: not unquote(expr(:bool, d, env))
      11 -> given({pick([:int, :num, :bool, :list, :tuple, :map, :text]), expr(:any, d, env)})
      12 -> quote do: unquote(expr(:any, d, env)) in unquote(expr(:list, d, env))
      13 -> quote do: Enum.member?(unquote(expr(:list, d, env)), unquote(expr(:any, d, env)))
      14 -> quote do: Enum.any?(unquote(expr(:list, d, env)), unquote(function(:bool, d, env)))
      15 -> quote do: Enum.all?(unquote(expr(:list, d, env)), unquote(function(:bool, d, env)))
      16 -> quote do: is_nil(unquote(expr(:any, d, env)))
      17 -> quote do: is_map_key(unquote(expr(:map, d, env)), unquote(expr(:any, d, env)))
      18 -> quote do: Enum.empty?(unquote(expr(:list, d, env)))
    end
  end

  defp made(:list, d, env) do
    case uniform(18) do
      1 ->
        [expr(:any, d, env)]

      2 ->
        [expr(:any, d, env), expr(:any, d, env)]

      n when n <= 5 ->
        [{:|, [], [expr(:any, d, env), expr(:list, d, env)]}]

      n when n <= 8 ->
        quote do: unquote(expr(:list, d, env)) ++ unquote(expr(:list, d, env))

      9 ->
        quote do: tl(unquote(expr(:list, d, env)))

      n when n <= 11 ->
        quote do: Enum.map(unquote(expr(:list, d, env)), unquote(function(:any, d, env)))

      12 ->
        quote do: Enum.filter(unquote(expr(:list, d, env)), unquote(function(:bool, d, env)))

      13 ->
        quote do: Enum.reverse(unquote(expr(:list, d, env)))

      14 ->
        quote do: Enum.take(unquote(expr(:list, d, env)), unquote(expr(:int, d, env)))

      15 ->
        quote do: Enum.drop(unquote(expr(:list, d, env)), unquote(expr(:int, d, env)))

      16 ->
        quote do: unquote(expr(:list, d, env)) -- unquote(expr(:list, d, env))

      17 ->
        quote do: Tuple.to_list(unquote(expr(:tuple, d, env)))

      18 ->
        comprehension(d, env)
    end
  end

  defp made(:tuple, d, env) do
    case uniform(5) do
      1 ->
        {:{}, [], [expr(:any, d, env)]}

      2 ->
        {expr(:any, d, env), expr(:any, d, env)}

      3 ->
        {:ok, expr(:any, d, env)}

      4 ->
        {:{}, [], [expr(:any, d, env), expr(:any, d, env), expr(:any, d, env)]}

      5 ->
        quote do:
                put_elem(
                  unquote(expr(:tuple, d, env)),
                  unquote(expr(:int, 0, env)),
                  unquote(expr(:any, d, env))
                )
    end
  end

  defp made(:map, d, env) do
    case uniform(7) do
      1 ->
        {:%{}, [], [a: expr(:any, d, env)]}

      2 ->
        {:%{}, [], [{expr(:any, 0, env), expr(:any, d, env)}]}

      3 ->
        {:%{}, [],
         [{expr(:any, 0, env), expr(:any, d, env)}, {expr(:any, 0, env), expr(:any, d, env)}]}

      4 ->
        quote do:
                Map.put(
                  unquote(expr(:map, d, env)),
                  unquote(expr(:any, d, env)),
                  unquote(expr(:any, d, env))
                )

      5 ->
        quote do: Map.delete(unquote(expr(:map, d, env)), unquote(expr(:any, d, env)))

      6 ->
        {:%{}, [], [{:|, [], [expr(:map, d, env), [a: expr(:any, d, env)]]}]}

      7 ->
        quote do: Map.merge(unquote(expr(:map, d, env)), unquote(expr(:map, d, env)))
    end
  end

  defp made(:text, d, env) do
    case uniform(4) do
      1 -> quote do: unquote(expr(:text, d, env)) <> unquote(expr(:text, d, env))
      2 -> quote do: Integer.to_string(unquote(expr(:int, d, env)))
      3 -> quote do: String.upcase(unquote(expr(:text, d, env)))
      4 -> quote do: to_string(unquote(expr(pick([:text, :int, :atom]), d, env)))
    end
  end

  defp made(:atom, d, env), do: quote(do: unquote(expr(:bool, d, env)) && unquote(literal(:atom)))

  defp made(:mixed, d, env) do
    case uniform(8) do
      1 ->
        quote do: elem(unquote(expr(:tuple, d, env)), unquote(expr(:int, 0, env)))

      2 ->
        quote do: Map.get(unquote(expr(:map, d, env)), unquote(expr(:any, d, env)))

      3 ->
        quote do:
                Map.get(
                  unquote(expr(:map, d, env)),
                  unquote(expr(:any, d, env)),
                  unquote(expr(:any, d, env))
                )

      4 ->
        quote do: Map.fetch(unquote(expr(:map, d, env)), unquote(expr(:any, d, env)))

      5 ->
        quote do: List.first(unquote(expr(:list, d, env)))

      6 ->
        quote do: unquote(expr(:any, d, env)) || unquote(expr(:any, d, env))

      7 ->
        quote do: Enum.at(unquote(expr(:list, d, env)), unquote(expr(:int, d, env)))

      8 ->
        {{:., [], [function(:any, d, env)]}, [], [expr(:any, d, env)]}
    end
  end

  defp function(kind, d, env) do
    v = variable()
    {:fn, [], [{:->, [], [[v], expr(kind, max(d - 1, 0), [{:any, v} | env])]}]}
  end

  defp comprehension(d, env) do
    v = variable()
    inner = [{:any, v} | env]

    quote do:
            for(
              unquote(v) <- unquote(expr(:list, d, env)),
              unquote(expr(:bool, 0, inner)),
              do: unquote(expr(:any, max(d - 1, 0), inner))
            )
  end

  # A private function with this body, and a call of it.
  defp helper(body, arguments) do
    state = Process.get(__MODULE__)
    name = :"help_#{state.next}"
    [p, q] = [Macro.var(:p, nil), Macro.var(:q, nil)]
    code = quote do: defp(unquote(name)(unquote(p), unquote(q)), do: unquote(body))
    Process.put(__MODULE__, %{next: state.next + 1, helpers: [code | state.helpers]})
    {name, [], arguments}
  end

  defp variable do
    state = Process.get(__MODULE__)
    Process.put(__MODULE__, %{state | next: state.next + 1})
    Macro.var(:"v#{state.next}", nil)
  end

  # -- Changes -----------------------------------------------------------------------------------

  # Changes one random place, if one of a few tries finds a place where something fits.
  defp vary(code, env), do: vary(code, env, 12)

  defp vary(code, _, 0), do: {:__block__, [], [code]}

  defp vary(code, env, tries) do
    at = uniform(size(code)) - 1

    {changed, _} =
      walk(code, 0, fn node, number -> if number == at, do: change(node, env), else: node end)

    if changed == code, do: vary(code, env, tries - 1), else: changed
  end

  defp size(code), do: code |> walk(0, fn node, _ -> node end) |> elem(1)

  # Goes only to places where an expression stands. Patterns, guards and heads are left alone.
  defp walk(code, number, fun) do
    case fun.(code, number) do
      ^code -> inside(code, number + 1, fun)
      changed -> {changed, number + 1}
    end
  end

  defp inside({:fn, meta, clauses}, number, fun),
    do: bodies(clauses, number, fun, &{:fn, meta, &1})

  defp inside({:case, meta, [subject, [do: clauses]]}, number, fun) do
    {subject, number} = walk(subject, number, fun)
    bodies(clauses, number, fun, &{:case, meta, [subject, [do: &1]]})
  end

  defp inside({form, _, arguments} = code, number, _)
       when form in [:with, :try, :cond, :for, :^, :<<>>] or not is_list(arguments),
       do: {code, number}

  defp inside({:=, meta, [pattern, value]}, number, fun) do
    {value, number} = walk(value, number, fun)
    {{:=, meta, [pattern, value]}, number}
  end

  defp inside({:|, meta, [left, right]}, number, fun) do
    {left, number} = walk(left, number, fun)
    {right, number} = if(is_list(right), do: {right, number}, else: walk(right, number, fun))
    {{:|, meta, [left, right]}, number}
  end

  defp inside({:%{}, meta, pairs}, number, fun) do
    {pairs, number} =
      Enum.map_reduce(pairs, number, fn
        {key, value}, number ->
          {value, number} = walk(value, number, fun)
          {{key, value}, number}

        other, number ->
          {other, number}
      end)

    {{:%{}, meta, pairs}, number}
  end

  defp inside({form, meta, arguments}, number, fun) do
    {arguments, number} = Enum.map_reduce(arguments, number, &argument(&1, &2, fun))
    {{form, meta, arguments}, number}
  end

  defp inside({left, right}, number, fun) do
    {left, number} = walk(left, number, fun)
    {right, number} = walk(right, number, fun)
    {{left, right}, number}
  end

  defp inside(list, number, fun) when is_list(list),
    do: Enum.map_reduce(list, number, &argument(&1, &2, fun))

  defp inside(other, number, _), do: {other, number}

  # The branches of an `if`.
  defp argument([{:do, yes}], number, fun) do
    {yes, number} = walk(yes, number, fun)
    {[do: yes], number}
  end

  defp argument([{:do, yes}, {:else, no}], number, fun) do
    {yes, number} = walk(yes, number, fun)
    {no, number} = walk(no, number, fun)
    {[do: yes, else: no], number}
  end

  defp argument({:|, _, _} = code, number, fun), do: inside(code, number, fun)
  defp argument(code, number, fun), do: walk(code, number, fun)

  defp bodies(clauses, number, fun, build) do
    {clauses, number} =
      Enum.map_reduce(clauses, number, fn {:->, meta, [head, body]}, number ->
        {body, number} = walk(body, number, fun)
        {{:->, meta, [head, body]}, number}
      end)

    {build.(clauses), number}
  end

  # What people do to an expression. Not all of it is right.
  defp change({:|, _, _} = code, _), do: code
  # Its variable is used further on, and wrapped in something else it would be gone.
  defp change({:=, _, _} = code, _), do: code

  defp change(code, env) do
    fitting = changes(code)
    general = uniform(6)

    cond do
      fitting != [] and general != 1 -> pick(fitting)
      general <= 2 -> anywhere(code, env)
      true -> code
    end
  end

  # These fit everywhere, as long as the code uses no variables of its own surroundings.
  defp anywhere(code, env) do
    v = variable()
    outer = for {_, variable} <- env, do: variable

    {_, used} =
      Macro.prewalk(code, [], fn node, used ->
        {node,
         if(match?({n, _, c} when is_atom(n) and is_atom(c), node), do: [node | used], else: used)}
      end)

    pick(
      [
        quote(
          do:
            (
              unquote(v) = unquote(code)
              unquote(v)
            )
        ),
        quote(do: if(true, do: unquote(code), else: nil)),
        quote(
          do:
            case unquote(code) do
              unquote(v) -> unquote(v)
            end
        ),
        {{:., [], [{:fn, [], [{:->, [], [[v], v]}]}]}, [], [code]},
        quote(do: hd([unquote(code)])),
        quote(do: elem({unquote(code), 1}, 0)),
        quote(
          do:
            try do
              unquote(code)
            rescue
              _ -> nil
            end
        )
      ] ++ moved(code, outer, Enum.uniq(used))
    )
  end

  # Only the two arguments are known in a helper.
  defp moved(code, [x, y], used) do
    if used -- [x, y] == [] do
      body =
        Macro.prewalk(code, fn
          ^x -> Macro.var(:p, nil)
          ^y -> Macro.var(:q, nil)
          node -> node
        end)

      [helper(body, [x, y])]
    else
      []
    end
  end

  defp moved(_, _, _), do: []

  defp changes(number) when is_integer(number),
    do: [number + 1, number * 1.0, quote(do: 0 + unquote(number))]

  defp changes(number) when is_float(number), do: [trunc(number), minus(number)]
  defp changes(nil), do: [false]
  defp changes(value) when is_boolean(value), do: [not value, nil]
  defp changes(text) when is_binary(text), do: [text <> "", text <> "a"]

  defp changes({a, b}),
    do: [{b, a}, {:{}, [], [a, b]}, quote(do: List.to_tuple([unquote(a), unquote(b)]))]

  defp changes([{:|, _, [a, b]}]),
    do: [
      quote(do: [unquote(a)] ++ unquote(b)),
      quote(do: List.insert_at(unquote(b), 0, unquote(a)))
    ]

  defp changes([a, b]),
    do: [[b, a], quote(do: [unquote(a) | [unquote(b)]]), quote(do: [unquote(a)] ++ [unquote(b)])]

  defp changes([a]), do: [quote(do: List.wrap(unquote(a))), quote(do: [unquote(a) | []])]

  defp changes({operator, meta, [a, b]})
       when operator in [:+, :*, :==, :===, :!=, :and, :or, :max, :min, :++],
       do: [{operator, meta, [b, a]} | changes_of(operator, meta, a, b)]

  defp changes({operator, meta, [a, b]}) when is_atom(operator),
    do: changes_of(operator, meta, a, b)

  defp changes({:not, _, [{operator, meta, [a, b]}]}) when operator in [:and, :or] do
    other = if operator == :and, do: :or, else: :and
    [{other, meta, [quote(do: not unquote(a)), quote(do: not unquote(b))]}]
  end

  defp changes({:not, _, [a]}), do: [quote(do: unquote(a) == false), quote(do: !unquote(a))]
  defp changes({:-, _, [a]}), do: [quote(do: 0 - unquote(a)), quote(do: -1 * unquote(a))]

  defp changes({:abs, _, [a]}),
    do: [
      quote(do: max(unquote(a), -unquote(a))),
      quote(do: if(unquote(a) < 0, do: -unquote(a), else: unquote(a)))
    ]

  defp changes({:length, _, [{:++, _, [a, b]}]}),
    do: [quote(do: length(unquote(a)) + length(unquote(b)))]

  defp changes({:length, _, [a]}),
    do: [
      quote(do: Enum.count(unquote(a))),
      quote(do: Enum.reduce(unquote(a), 0, fn _, n -> n + 1 end))
    ]

  defp changes({:hd, _, [a]}),
    do: [quote(do: List.first(unquote(a))), quote(do: Enum.at(unquote(a), 0))]

  defp changes({:tl, _, [a]}), do: [quote(do: Enum.drop(unquote(a), 1))]
  defp changes({:is_nil, _, [a]}), do: [quote(do: unquote(a) == nil), quote(do: !unquote(a))]

  defp changes({{:., _, [{:__aliases__, _, [:Enum]}, name]}, _, [a | rest]}),
    do: of_enum(name, a, rest)

  defp changes({{:., _, [{:__aliases__, _, [:Map]}, :get]}, _, [map, key]}),
    do: [
      quote(do: unquote(map)[unquote(key)]),
      quote(do: Map.get(unquote(map), unquote(key), nil)),
      quote(
        do:
          case unquote(map) do
            %{unquote(key_pattern(key)) => v} -> v
            _ -> nil
          end
      )
    ]

  defp changes({{:., _, [{:__aliases__, _, [:Map]}, :put]}, _, [map, key, value]}),
    do: [
      quote(do: Map.merge(unquote(map), %{unquote(key) => unquote(value)})),
      quote(do: Map.put_new(unquote(map), unquote(key), unquote(value)))
    ]

  defp changes(_), do: []

  # A key in a pattern has to be known. Any other would be a compile error.
  defp key_pattern(key) when is_atom(key) or is_number(key) or is_binary(key),
    do: if(key == 0.0, do: :a, else: key)

  defp key_pattern(_), do: :a

  defp changes_of(:+, _, a, {:+, _, [b, c]}),
    do: [quote(do: unquote(a) + unquote(b) + unquote(c))]

  defp changes_of(:+, _, a, b), do: [quote(do: unquote(a) - -unquote(b))]

  defp changes_of(:-, _, a, b),
    do: [quote(do: unquote(a) + -unquote(b)), quote(do: -(unquote(b) - unquote(a)))]

  defp changes_of(:*, _, a, 2), do: [quote(do: unquote(a) + unquote(a))]

  defp changes_of(:==, meta, a, b),
    do: [{:===, meta, [a, b]}, quote(do: not (unquote(a) != unquote(b)))]

  defp changes_of(:===, meta, a, b),
    do: [{:==, meta, [a, b]}, quote(do: not (unquote(a) !== unquote(b)))]

  defp changes_of(:<, _, a, b),
    do: [
      quote(do: unquote(b) > unquote(a)),
      quote(do: not (unquote(a) >= unquote(b))),
      quote(do: unquote(a) <= unquote(b))
    ]

  defp changes_of(:>=, _, a, b),
    do: [quote(do: unquote(b) <= unquote(a)), quote(do: not (unquote(a) < unquote(b)))]

  defp changes_of(:and, _, a, b),
    do: [
      quote(do: if(unquote(a), do: unquote(b), else: false)),
      quote(do: unquote(a) && unquote(b))
    ]

  defp changes_of(:or, _, a, b),
    do: [
      quote(do: if(unquote(a), do: true, else: unquote(b))),
      quote(do: unquote(a) || unquote(b))
    ]

  defp changes_of(:++, _, a, b),
    do: [
      quote(do: Enum.concat(unquote(a), unquote(b))),
      quote(do: Enum.reverse(Enum.reverse(unquote(a)), unquote(b)))
    ]

  defp changes_of(:in, _, a, b),
    do: [
      quote(do: Enum.any?(unquote(b), fn v -> v == unquote(a) end)),
      quote(do: Enum.member?(unquote(b), unquote(a)))
    ]

  defp changes_of(:<>, _, a, b),
    do: [quote(do: "#{unquote(a)}#{unquote(b)}"), quote(do: unquote(b) <> unquote(a))]

  defp changes_of(:max, _, a, b),
    do: [
      quote(do: if(unquote(a) >= unquote(b), do: unquote(a), else: unquote(b))),
      quote(do: if(unquote(a) > unquote(b), do: unquote(a), else: unquote(b)))
    ]

  defp changes_of(:min, _, a, b),
    do: [quote(do: if(unquote(a) <= unquote(b), do: unquote(a), else: unquote(b)))]

  defp changes_of(:||, _, a, b),
    do: [
      quote(do: if(unquote(a), do: unquote(a), else: unquote(b))),
      quote(do: unquote(a) or unquote(b))
    ]

  defp changes_of(:&&, _, a, b), do: [quote(do: if(unquote(a), do: unquote(b)))]
  defp changes_of(:elem, _, a, b), do: [quote(do: Enum.at(Tuple.to_list(unquote(a)), unquote(b)))]

  defp changes_of(:if, meta, test, do: yes, else: no),
    do: [
      {:if, meta, [quote(do: !unquote(test)), [do: no, else: yes]]},
      quote(
        do:
          case unquote(test) do
            true -> unquote(yes)
            _ -> unquote(no)
          end
      ),
      quote(
        do:
          case unquote(test) do
            x when x in [false, nil] -> unquote(no)
            _ -> unquote(yes)
          end
      ),
      {:if, meta, [test, [do: no, else: yes]]}
    ]

  defp changes_of(_, _, _, _), do: []

  defp of_enum(:map, list, [f]),
    do: [
      quote(do: for(v <- unquote(list), do: unquote(f).(v))),
      quote(do: Enum.reverse(Enum.map(Enum.reverse(unquote(list)), unquote(f)))),
      quote(do: Enum.flat_map(unquote(list), fn v -> [unquote(f).(v)] end)),
      quote(do: :lists.map(unquote(f), unquote(list)))
    ]

  defp of_enum(:filter, list, [f]),
    do: [
      quote(do: Enum.reject(unquote(list), fn v -> !unquote(f).(v) end)),
      quote(do: for(v <- unquote(list), unquote(f).(v), do: v)),
      quote(do: Enum.take_while(unquote(list), unquote(f)))
    ]

  defp of_enum(:reverse, list, []),
    do: [
      quote(do: :lists.reverse(unquote(list))),
      quote(do: Enum.reduce(unquote(list), [], fn v, all -> [v | all] end))
    ]

  defp of_enum(:any?, list, [f]),
    do: [
      quote(do: not Enum.all?(unquote(list), fn v -> !unquote(f).(v) end)),
      quote(do: Enum.filter(unquote(list), unquote(f)) != [])
    ]

  defp of_enum(:all?, list, [f]),
    do: [
      quote(do: not Enum.any?(unquote(list), fn v -> !unquote(f).(v) end)),
      quote(do: Enum.filter(unquote(list), unquote(f)) == unquote(list))
    ]

  defp of_enum(:empty?, list, []),
    do: [quote(do: unquote(list) == []), quote(do: length(unquote(list)) == 0)]

  defp of_enum(:sum, list, []),
    do: [
      quote(do: Enum.reduce(unquote(list), 0, fn v, all -> v + all end)),
      quote(do: Enum.sum(Enum.reverse(unquote(list))))
    ]

  defp of_enum(:member?, list, [value]),
    do: [
      quote(do: unquote(value) in unquote(list)),
      quote(do: Enum.any?(unquote(list), fn v -> v == unquote(value) end))
    ]

  defp of_enum(:take, list, [amount]),
    do: [
      quote(do: elem(Enum.split(unquote(list), unquote(amount)), 0)),
      quote(do: Enum.slice(unquote(list), 0, unquote(amount)))
    ]

  defp of_enum(:drop, list, [amount]),
    do: [quote(do: elem(Enum.split(unquote(list), unquote(amount)), 1))]

  defp of_enum(:count, list, []), do: [quote(do: length(unquote(list)))]
  defp of_enum(_, _, _), do: []

  defp pick(list), do: Enum.at(list, uniform(length(list)) - 1)
  defp uniform(n), do: :rand.uniform(n)
end
