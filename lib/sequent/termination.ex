defmodule Sequent.Termination do
  @moduledoc """
  Checks whether each function returns on all inputs allowed by its typespec.

  To return is to give a value. A function that always ends, but raises for some input, does not return in this sense.

  A call that is not followed may run forever. An answer that rests on such a call says so. Here that is settled where it
  can be: a function returns if every call that it makes returns, and if the calls that it makes to itself get smaller by
  one of the measures in `Sequent.Termination.Measure`.

  ## Why this is not circular

  Two things are taken for granted while a function is looked at, and each is settled afterwards.

    * **Other functions of the project return.** At the end, a function counts only if all functions that it leans on
      count already. Two functions that lean on each other never do.
    * **A smaller call of the function itself returns.** This is said only for arguments that fit the `@spec`, that pass
      `@requires`, and whose measure is smaller, but not below zero. There is no endless way down from any number, so each call comes to an end.
      All calls are compared by one and the same measure. With one measure for each of two calls, a function could go
      down by the first and up again by the second.

  A function that is given another one can return only if that one does. So for an argument that is a function, any pure
  function is taken that returns for all arguments of its type. What is found holds for calls with such a function only.

  `@spec`s of results are believed too. They are settled by `Sequent.Specs`, which asks only what is true *when* a function
  returns. So nothing that is found here is needed there.
  """

  alias Sequent.Answer
  alias Sequent.Cache
  alias Sequent.Claim
  alias Sequent.Contract
  alias Sequent.Engine.Session
  alias Sequent.Eval.Call
  alias Sequent.Eval.Handed
  alias Sequent.Program
  alias Sequent.Specs
  alias Sequent.State
  alias Sequent.Term
  alias Sequent.Termination.Measure
  alias Sequent.Types
  alias Sequent.Types.Form

  @typedoc """
  What a function needs in order to return: other functions that do, `@spec`s that hold, and models that are right, see
  `Sequent.Modelled`.
  """
  @type needs :: %{
          required(:ends) => [Program.function_id()],
          required(:specs) => [Specs.id()],
          optional(:models) => [Answer.assumption()]
        }

  @doc """
  Checks functions, then the functions they lean on, and so on.

  Gives what each function needs. Functions for which nothing was found are left out.
  """
  @spec collect(Program.t(), [Program.function_id()], keyword()) ::
          {:ok, %{Program.function_id() => needs()}} | {:error, term()}
  def collect(program, functions, opts), do: collect(program, functions, %{}, opts)

  defp collect(program, functions, known, opts) do
    missing =
      for function <- Enum.uniq(functions),
          not is_map_key(known, function),
          Program.defined?(program, function),
          do: function

    if missing == [] do
      {:ok, for({function, %{} = needs} <- known, into: %{}, do: {function, needs})}
    else
      ensured = Keyword.get(opts, :ensured, false)
      trusts = if is_boolean(ensured), do: ensured, else: :known

      ask = fn function, session ->
        key = {:returns, function, ensured}

        case Program.recall(program, key) do
          {:ok, needs} ->
            {needs, session}

          :error ->
            {needs, session} = check(program, function, Session.forgive(session), ensured)
            Program.put(program, key, needs)
            {needs, session}
        end
      end

      work = %{before: fn _ -> :ok end, known: & &1, ask: ask}

      with {:ok, results} <- Cache.each(program, {{:returns, trusts}, missing}, opts, work) do
        next = for %{ends: ends} <- results, function <- ends, do: function
        known = missing |> Enum.zip(results) |> Map.new() |> Map.merge(known)
        collect(program, next, known, opts)
      end
    end
  end

  @doc """
  The functions that return, given what each needs and which `@spec`s hold.

  This starts with functions that need nothing and goes up from there.

      iex> needs = %{a: %{ends: [:b], specs: []}, b: %{ends: [], specs: []}, c: %{ends: [:d], specs: []}, d: %{ends: [:c], specs: []}}
      iex> needs |> Sequent.Termination.settle(MapSet.new()) |> Enum.sort()
      [:a, :b]
  """
  @spec settle(%{function => needs()}, MapSet.t(function)) :: [function] when function: term()
  def settle(needs, kept), do: settle(needs, kept, [])

  defp settle(needs, kept, ending) do
    next =
      for {function, %{ends: ends, specs: specs}} <- needs,
          Enum.all?(ends, &(&1 in ending)) and Enum.all?(specs, &(&1 in kept)),
          do: function

    if length(next) == length(ending), do: next, else: settle(needs, kept, next)
  end

  @doc """
  What one function needs in order to return, or `nil` if that was not found. `ensured` are functions that are known to keep
  their `@ensures`.
  """
  @spec check(Program.t(), Program.function_id(), Claim.session(), MapSet.t() | false) ::
          {needs() | nil, Claim.session()}
  def check(program, function, session, ensured \\ false) do
    # With several clauses in a `@spec`, a smaller call could be one of another clause.
    case Program.signatures(program, function) do
      [signature] ->
        case check_one(program, function, signature, {ensured, false}, session) do
          {nil, session} -> further(program, function, signature, ensured, session)
          found -> found
        end

      _ ->
        {nil, session}
    end
  catch
    {:sequent, :out_of_fuel} -> {nil, session}
  end

  # A smaller call has to pass the `@requires` too, and that can be hard to see.
  defp further(program, function, signature, ensured, session) do
    if Contract.of(program, function, :requires) == [],
      do: {nil, session},
      else: check_one(program, function, signature, {ensured, true}, Session.forgive(session))
  end

  defp check_one(
         program,
         {side, module, _, _} = function,
         {types, result, bounds},
         {ensured, follow?},
         session
       ) do
    scope = Form.scope(side, module, bounds)

    state =
      State.new(program,
        trust_specs: true,
        generic_specs: true,
        trust_ends: true,
        trust_ensures: ensured,
        equations: follow?
      )

    {arguments, state} =
      Enum.map_reduce(types, %{state | side: side, module: module}, fn type, state ->
        {value, state} = Types.input(state, {type, scope})
        {Types.given(value, {type, scope}), state}
      end)

    state = if follow?, do: Call.follow(state, function, arguments), else: state
    {allowed, state} = Call.allowed(state, function, arguments)
    {value, state} = state |> State.fact(allowed) |> Call.read(function, arguments)
    state = Handed.out(state, function, value, {result, scope})

    case for %{function: ^function} = call <- state.calls, do: call do
      [] ->
        returns(session, state)

      own ->
        program
        |> Measure.candidates(Enum.map(types, &{&1, scope}), changing(arguments, own))
        |> Measure.likely(arguments, Enum.map(own, & &1.arguments))
        |> first(
          session,
          &returns(&2, smaller(state, {function, types, scope}, arguments, own, &1))
        )
    end
  end

  # A question that runs out of steps is rarely the right measure, so there is no second attempt with more of them. After
  # some of those the code is too large for this.
  @most_exhausted 2

  defp first([], session, _), do: {nil, session}

  defp first([measure | rest], session, ask) do
    case ask.(measure, session) do
      {nil, session} when session.exhausted < @most_exhausted -> first(rest, session, ask)
      other -> other
    end
  end

  # The positions at which some call to itself has another argument.
  defp changing(arguments, calls) do
    for {argument, at} <- Enum.with_index(arguments),
        Enum.any?(calls, &(Enum.at(&1.arguments, at).term != argument.term)),
        do: at
  end

  # What is known about the calls of a function to itself, if this measure is the right one.
  defp smaller(state, {function, types, scope}, arguments, calls, measure) do
    {whole, state} = Measure.of(state, measure, arguments)

    Enum.reduce(calls, state, fn call, state ->
      {part, state} = Measure.of(state, measure, call.arguments)
      {fits, state} = Call.arguments_fit(state, types, call.arguments, scope)
      {allowed, state} = Call.allowed(state, function, call.arguments)
      smaller = Term.all([fits, allowed, {:>=, [part, 0]}, {:<, [part, whole]}])
      State.fact(state, Term.any([Term.negate(smaller), Term.negate(call.raises)]))
    end)
  end

  defp returns(session, state) do
    case Claim.holds(session, state, Term.negate(state.raised), retry: false) do
      {:proved, session} -> {needs(state), session}
      {_, session} -> {nil, session}
    end
  end

  # A walk over something that is not known to be a list may run code of the project.
  defp needs(state) do
    walked = State.walked(state)

    if Enum.all?(walked, &match?({:model, _, _}, &1)),
      do: %{ends: Enum.sort(state.ends), specs: Enum.sort(state.trusted), models: walked}
  end

  @doc """
  The models on which it rests that a function returns: its own, those of the functions that it needs, and those of the `@spec`s,
  see `Sequent.Specs.settle/4`.

      iex> needs = %{a: %{ends: [:b], specs: []}, b: %{ends: [:a], specs: [:s], models: [:m]}, c: %{ends: [], specs: []}}
      iex> {Sequent.Termination.models(needs, :a, %{s: [:n]}), Sequent.Termination.models(needs, :c, %{s: [:n]})}
      {[:m, :n], []}
  """
  @spec models(%{function => needs()}, function, %{Specs.id() => [Answer.assumption()]}) ::
          [Answer.assumption()]
        when function: term()
  def models(needs, function, by_spec),
    do: needs |> models([function], by_spec, %{}, []) |> Enum.uniq() |> Enum.sort()

  defp models(_, [], _, _, found), do: found

  defp models(needs, [function | rest], by_spec, seen, found) when is_map_key(seen, function),
    do: models(needs, rest, by_spec, seen, found)

  defp models(needs, [function | rest], by_spec, seen, found) do
    own = Map.fetch!(needs, function)
    specs = Enum.flat_map(own.specs, &Map.get(by_spec, &1, []))
    found = Map.get(own, :models, []) ++ specs ++ found
    models(needs, own.ends ++ rest, by_spec, Map.put(seen, function, true), found)
  end

  @doc "The answer about a function that was found to return, as long as some models are right."
  @spec settled(Answer.t(), [Answer.assumption()]) :: Answer.t()
  def settled(answer, models)

  def settled(%Answer{kind: kind} = answer, _) when kind in [:empty_requires, :wrong_example],
    do: answer

  def settled(%Answer{assumptions: [{:trusted, _}]} = answer, _), do: answer

  def settled(%Answer{verdict: verdict} = answer, _) when verdict in [:refuted, :proved],
    do: answer

  def settled(%Answer{claim: {:never_raises, _}} = answer, models) do
    verdict = if models == [], do: :proved, else: :proved_if

    # That a function in an argument returns is part of the claim, see above. Nobody has proved it.
    needed = for {:returns, {_, _, _} = what, _} <- answer.assumptions, do: {:returns, what, nil}
    shown = needed ++ Enum.reject(answer.assumptions, &match?({:returns, _, _}, &1))

    %{
      answer
      | verdict: verdict,
        kind: nil,
        detail: nil,
        sites: [],
        assumptions: models,
        leans_on: Enum.uniq(answer.leans_on ++ (shown -- models))
    }
  end

  def settled(%Answer{claim: {:keeps_spec, _}, verdict: verdict} = answer, models)
      when verdict in [:proved_if, :proved_if_returns] do
    without = Enum.reject(answer.assumptions, &match?({:returns, _, _}, &1))
    assumptions = Enum.uniq(without ++ models)

    Specs.drop(%{answer | verdict: :proved_if, sites: [], assumptions: assumptions}, fn _ ->
      false
    end)
  end

  def settled(answer, _), do: answer
end
