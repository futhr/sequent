defmodule Sequent.Purity do
  @moduledoc """
  Decides whether a function is pure: same arguments, same result, and nothing else touched.

  A function is pure when everything that it can reach is on the lists of `Sequent.Library`. A call that is only
  known when the program runs, a `receive`, or a function without readable code makes it impure.

  A function that makes a new thing each time, such as `Regex.compile/1`, is not pure. It can be run all the same, see
  `touches_nothing?/2`.

  One assumption is built in: walking a value, turning it into text, or comparing it has no effects of its own.
  A stream over a file breaks that assumption.
  """

  alias Sequent.Calls
  alias Sequent.Library
  alias Sequent.Program

  @doc "Is this function pure?"
  @spec pure?(Program.t(), Program.function_id()) :: boolean()
  def pure?(program, {side, module, name, arity}) do
    function = {Program.side_of(program, side, module), module, name, arity}

    Program.remember(program, {:pure, function}, fn ->
      search(program, [function], %{})
    end)
  end

  @doc """
  Is this function pure as far as a proof is concerned?

  A function with a model counts as pure when the model is, see `Sequent.Modelled`. The proof says that it leans on that. This is
  never a reason to run something: whether that is safe depends on the real functions, and so on `pure?/2`.
  """
  @spec taken_as_pure?(Program.t(), Program.function_id()) :: boolean()
  def taken_as_pure?(%{models: models} = program, function) when models == %{},
    do: pure?(program, function)

  def taken_as_pure?(program, {side, module, name, arity}) do
    function = {Program.side_of(program, side, module), module, name, arity}

    Program.remember(program, {:taken_as_pure, function}, fn ->
      search(program, [function], %{modelled: true})
    end)
  end

  @doc """
  Is this function pure, except that a part of its result may be new each time?

  Then it can be run. Two calls with the same arguments may still differ, so no proof takes them for equal.
  """
  @spec touches_nothing?(Program.t(), Program.function_id()) :: boolean()
  def touches_nothing?(program, {side, module, name, arity}) do
    function = {Program.side_of(program, side, module), module, name, arity}

    Program.remember(program, {:touches_nothing, function}, fn ->
      search(program, [function], %{new: true})
    end)
  end

  @doc """
  What makes a function impure: a function from outside of the project that is not pure, or what `Sequent.Calls` says about a
  call that is not known. `nil` for a pure function.
  """
  @spec blame(Program.t(), Program.function_id()) :: Calls.t() | nil
  def blame(program, {side, module, name, arity}),
    do: first(program, [{Program.side_of(program, side, module), module, name, arity}], [])

  defp first(_, [], _), do: nil
  defp first(_, [{:not_known, what} | _], _), do: what

  defp first(program, [{side, module, name, arity} = function | rest], seen) do
    mfa = {module, name, arity}

    cond do
      function in seen or pure?(program, function) ->
        first(program, rest, seen)

      not Program.own?(program, module) ->
        mfa

      calls = Calls.of(program, function) ->
        next =
          for call <- calls do
            case call do
              {module, name, arity} ->
                {Program.side_of(program, side, module), module, name, arity}

              other ->
                {:not_known, other}
            end
          end

        first(program, rest ++ next, [function | seen])

      true ->
        mfa
    end
  end

  @doc """
  Can this function be run on made-up arguments without harm?

  Pure functions can. So can those that keep something in the process dictionary, because each call has a process of
  its own. A function that arrives as an argument may be called too: it is one that `Sequent.Generate` made.
  """
  @spec harmless?(Program.t(), Program.function_id()) :: boolean()
  def harmless?(program, {side, module, name, arity}) do
    function = {Program.side_of(program, side, module), module, name, arity}

    Program.remember(program, {:harmless, function}, fn -> contained(program, [function], %{}) end)
  end

  defp contained(_, [], _), do: true

  defp contained(program, [:function | rest], seen), do: contained(program, rest, seen)
  defp contained(_, [other | _], _) when is_atom(other), do: false

  defp contained(program, [{side, module, name, arity} = function | rest], seen) do
    known? =
      is_map_key(seen, function) or Library.own_process?({module, name, arity}) or
        (Library.purity({module, name, arity}) in [:pure, :new] and
           not Library.makes_function?({module, name, arity}))

    cond do
      known? -> contained(program, rest, seen)
      Library.purity({module, name, arity}) != :unlisted -> false
      true -> contained_code(program, side, function, rest, Map.put(seen, function, true))
    end
  end

  defp contained_code(program, side, function, rest, seen) do
    case Calls.of(program, function) do
      nil ->
        false

      calls ->
        next =
          Enum.map(calls, fn
            {module, name, arity} -> {Program.side_of(program, side, module), module, name, arity}
            other -> other
          end)

        contained(program, next ++ rest, seen)
    end
  end

  @doc "Is everything that this piece of code calls pure, as far as a proof is concerned?"
  @spec pure_code?(Program.t(), Program.side(), module(), Macro.t()) :: boolean()
  def pure_code?(program, side, module, code) do
    program
    |> Calls.in_code(side, module, code)
    |> Enum.all?(&pure_call?(program, side, &1))
  end

  @doc "The same for one call, seen from code of the given side."
  @spec pure_call?(Program.t(), Program.side(), Calls.t()) :: boolean()
  def pure_call?(program, side, {module, name, arity}),
    do: taken_as_pure?(program, {side, module, name, arity})

  def pure_call?(_, _, _), do: false

  @doc """
  Reads everything that a function can run, for the notes of `Sequent.Reads`. Pure functions of the standard library are not
  followed. When only the module of a call is not known, it can be each one that has such a function.
  """
  @spec follow(Program.t(), Program.function_id()) :: :ok
  def follow(program, function), do: follow(program, [function], %{})

  defp follow(_, [], _), do: :ok

  defp follow(program, [next | rest], seen) when is_map_key(seen, next),
    do: follow(program, rest, seen)

  defp follow(program, [{_, module, name, arity} = function | rest], seen) do
    calls =
      if Library.purity({module, name, arity}) == :unlisted,
        do: Calls.of(program, function) || [],
        else: []

    called = for {module, name, arity} <- calls, do: {:new, module, name, arity}

    unknown =
      if :dynamic in calls, do: anywhere(program, Calls.unknown(program, function)), else: []

    follow(program, called ++ unknown ++ rest, Map.put(seen, function, true))
  end

  defp anywhere(program, :any) do
    Program.note(program, :project, nil)
    []
  end

  defp anywhere(program, names) do
    for {name, arity} = function <- names,
        module <- Program.with_public(program, function),
        do: {:new, module, name, arity}
  end

  # Only the answer for the function that was asked about is remembered. Inside a cycle, an answer for
  # another function could come too early.
  defp search(_, [], _), do: true

  defp search(program, [{_, module, name, arity} = function | rest], seen) do
    model = if is_map_key(seen, :modelled), do: Program.model(program, {module, name, arity})

    cond do
      is_map_key(seen, function) ->
        search(program, rest, seen)

      # The model has to be pure by itself. If it hands a part of the work to the real function, that one counts.
      model ->
        pure?(program, model) and search(program, rest, seen)

      true ->
        search_lists(program, function, rest, seen)
    end
  end

  defp search_lists(program, {side, module, name, arity} = function, rest, seen) do
    case Library.purity({module, name, arity}) do
      :pure -> search(program, rest, seen)
      :new -> is_map_key(seen, :new) and search(program, rest, seen)
      :effect -> false
      :unlisted -> search_code(program, side, function, rest, Map.put(seen, function, true))
    end
  end

  defp search_code(program, side, function, rest, seen) do
    calls = Calls.of(program, function)

    if calls != nil and Enum.all?(calls, &is_tuple/1) do
      next =
        for {module, name, arity} <- calls do
          {Program.side_of(program, side, module), module, name, arity}
        end

      search(program, next ++ rest, seen)
    else
      false
    end
  end
end
