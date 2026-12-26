defmodule Sequent.Eval.Try do
  @moduledoc """
  Reads `try` with `rescue`, `catch`, `else` and `after`.

  What went wrong inside the body is described by three values: the kind (`:error`, `:throw` or `:exit`), the reason,
  and the exception that `rescue` would see. A `throw` of a known value stays known, and so does an exception that
  the program built itself. Everything else about a failure is unknown, but the same failure gives the same
  three values.

  A call that is not understood may also run forever. No handler ends that, so then the whole `try` does not return. A call
  that breaks the `@requires` of what it calls is not ended by a handler either.
  """

  alias Sequent.Eval
  alias Sequent.Eval.Pattern
  alias Sequent.State
  alias Sequent.Term
  alias Sequent.Value

  @typep failure :: %{kind: Value.t(), reason: Value.t(), exception: Value.t()}

  @doc "Reads the parts of a `try`. `code` is the whole expression."
  @spec read(State.t(), keyword(), Macro.t()) :: Eval.result()
  def read(state, options, code) do
    handled? = Enum.any?([:rescue, :catch], &options[&1])
    earlier = Term.any([state.before, state.raised])

    {value, body} =
      State.scoped(%{state | raised: false, before: earlier}, &Eval.expr(&1, options[:do]))

    sites = Enum.take(body.sites, length(body.sites) - length(state.sites))

    # With handlers, the failure of the body is over. Without them, it goes on.
    after_body =
      if handled?,
        do: lasting(%{body | raised: state.raised, sites: state.sites}, sites),
        else: %{body | raised: Term.any([state.raised, body.raised])}

    {value, done} =
      State.branch(
        %{after_body | before: state.before, line: state.line},
        if(handled?, do: body.raised, else: false),
        &handlers(&1, options, sites, code),
        &otherwise(&1, options[:else], value)
      )

    if options[:after], do: finally(done, value, options[:after], earlier), else: {value, done}
  end

  # What goes wrong in the body and is not over when it is handled.
  defp lasting(state, sites) do
    sites
    |> Enum.reverse()
    |> Enum.reduce(state, fn site, state ->
      cond do
        State.broken_contract?(site.reason) ->
          again(state, site, site.when)

        State.unknown_reason?(site.reason) ->
          {endless, state} = State.endless(state, site.cause)
          again(state, site, Term.all([site.when, endless]))

        true ->
          state
      end
    end)
  end

  # The place is the call, not the `try` around it.
  defp again(state, site, condition) do
    case State.raise_if(state, condition, site.reason) do
      %{sites: [added | earlier]} = after_call when earlier == state.sites ->
        %{after_call | sites: [%{added | at: site.at, cause: site.cause} | earlier]}

      after_call ->
        after_call
    end
  end

  defp otherwise(state, nil, value), do: {value, state}

  defp otherwise(state, clauses, value) do
    Eval.clauses(state, Eval.arrows(clauses), [value], &never(&1, {:no_clause, :try}))
  end

  # `after` runs whether or not the body raised, but only if the `try` was reached.
  defp finally(state, value, code, earlier) do
    {_, inner} = State.scoped(%{state | raised: false, before: earlier}, &Eval.expr(&1, code))
    {value, %{inner | raised: Term.any([state.raised, inner.raised]), before: state.before}}
  end

  # -- Handlers ----------------------------------------------------------------------------------

  defp handlers(state, options, sites, code) do
    {failure, state} = failure(state, sites, code)

    clauses =
      Enum.map(options[:rescue] || [], &{:rescue, &1}) ++
        Enum.map(options[:catch] || [], &{:catch, &1})

    handle(state, clauses, failure)
  end

  # No handler fits, so the failure goes on.
  defp handle(state, [], failure), do: never(state, {:not_handled, failure.kind, failure.reason})

  defp handle(state, [{:rescue, {:->, _, [[pattern], body]}} | rest], failure) do
    {error, state} = State.literal(state, :error)
    {fits, variables, state} = exception(state, pattern, failure)

    State.branch(
      state,
      Term.all([Value.same(failure.kind, error), fits]),
      &Eval.expr(State.bind(&1, variables), body),
      &handle(&1, rest, failure)
    )
  end

  defp handle(state, [{:catch, clause} | rest], failure) do
    [{meta, patterns, guards, body}] = Eval.arrows([clause])
    patterns = if length(patterns) == 1, do: [:throw | patterns], else: patterns
    values = [failure.kind, failure.reason]
    Eval.clauses(state, [{meta, patterns, guards, body}], values, &handle(&1, rest, failure))
  end

  # `rescue name`, `rescue Module` or `rescue name in [Module]`.
  defp exception(state, {:in, _, [name, modules]}, failure) when is_list(modules) do
    {_, variables, state} = exception(state, name, failure)
    {key, state} = State.literal(state, :__struct__)
    {_, struct, state} = State.lookup(state, failure.exception, key)

    {conditions, state} =
      Enum.map_reduce(modules, state, fn
        # Stands for all errors that are not exceptions of Elixir.
        ErlangError, state ->
          State.apply_unknown(state, :erlang_error, :Bool, [
            failure.reason.term,
            failure.exception.term
          ])

        module, state ->
          {module, state} = State.literal(state, module)
          {Value.same(struct, module), state}
      end)

    {Term.any(conditions), variables, state}
  end

  defp exception(state, {:in, _, [name, {:_, _, _}]}, failure),
    do: exception(state, name, failure)

  defp exception(state, name, failure), do: Pattern.match_all(state, [name], [failure.exception])

  # -- What went wrong ---------------------------------------------------------------------------

  # The sites cannot fail together: each one says that nothing failed before it.
  @spec failure(State.t(), [State.site()], Macro.t()) :: {failure(), State.t()}
  defp failure(state, sites, code) do
    {start, state} = unknown(state, code, Enum.all?(sites, &error?(&1.reason)))

    Enum.reduce(sites, {start, state}, fn site, {failure, state} ->
      {here, state} = at_site(state, site.reason, start)
      {kind, state} = State.choose(state, site.when, here.kind, failure.kind)
      {reason, state} = State.choose(state, site.when, here.reason, failure.reason)
      {exception, state} = State.choose(state, site.when, here.exception, failure.exception)
      {%{kind: kind, reason: reason, exception: exception}, state}
    end)
  end

  defp at_site(state, {kind, value}, start) when kind in [:throw, :exit] do
    {kind, state} = State.literal(state, kind)
    {%{start | kind: kind, reason: value}, state}
  end

  defp at_site(state, {:not_handled, kind, reason}, start),
    do: {%{start | kind: kind, reason: reason}, state}

  defp at_site(state, reason, start) do
    {error, state} = State.literal(state, :error)

    case reason do
      {:raise, %Value{known: {:map, %{__struct__: _, __exception__: _}}} = exception} ->
        {%{kind: error, reason: exception, exception: exception}, state}

      _ ->
        {if(error?(reason), do: %{start | kind: error}, else: start), state}
    end
  end

  defp error?({kind, _}) when kind in [:throw, :exit], do: false
  defp error?({:not_handled, _, _}), do: false
  defp error?(reason), do: not State.unknown_reason?(reason)

  # The failure depends on the code, on the values it takes from outside, and on what the world has said.
  defp unknown(state, code, error?) do
    {text, taken, state} = Eval.text(state, code, nil)
    state = State.note_unknown(state, :rescue)
    taken = [state.history | Enum.map(taken, & &1.term)]
    {kind, state} = part(state, :kind, text, taken)
    {reason, state} = part(state, :reason, text, taken)
    {exception, state} = part(state, :exception, text, taken)

    {kinds, state} = Enum.map_reduce([:error, :throw, :exit], state, &State.literal(&2, &1))
    state = State.fact(state, Term.any(Enum.map(kinds, &Value.same(kind, &1))))
    state = state |> State.fact(Value.is(:M, exception)) |> State.note_map(exception)
    {%{kind: if(error?, do: hd(kinds), else: kind), reason: reason, exception: exception}, state}
  end

  defp part(state, name, text, taken) do
    {term, state} =
      if state.settings.repeatable,
        do: State.apply_unknown(state, {:failure, name, text}, :V, taken),
        else: State.fresh(state, :V)

    State.name_value(state, Value.new(term))
  end

  defp never(state, reason), do: {State.nothing(), State.raise_if(state, true, reason)}
end
