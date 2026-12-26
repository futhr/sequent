defmodule Sequent.Unhandled do
  @moduledoc """
  Finds calls whose caller has no clause for something that can come back, and errors that get lost.

  `Sequent.Results` finds the places by looking at the code alone. Here the engine is asked about each of them: can this result
  arrive there at all, for arguments that the caller can get? What it can rule out is dropped.

  What is left is no proof of a failure. A function that is private may only be called in ways that never lead there, and
  what comes back may depend on something that is not understood. So it is a list to read, and it does not change the exit code.
  """

  alias Sequent.Claim
  alias Sequent.Engine.Session
  alias Sequent.Eval.Call
  alias Sequent.Eval.Pattern
  alias Sequent.Kept
  alias Sequent.Program
  alias Sequent.Results
  alias Sequent.State
  alias Sequent.Term
  alias Sequent.Types
  alias Sequent.Types.Form

  @typedoc """
  One place, and the results it is about, which are all of one `kind`:

    * `:missing` - no clause takes them;
    * `:promised` - the same, but only the `@spec` of the function that was called lists them, and its code shows nothing of the kind;
    * `:lost` - only a last `_ ->` takes these errors, and what it gives is no error.
  """
  @type t :: %{
          kind: :missing | :promised | :lost,
          function: mfa(),
          form: :case | :with,
          file: String.t() | nil,
          line: non_neg_integer(),
          results: [source()]
        }

  @typedoc "A result as text, the function that makes it, and where. `by` is explained in `Sequent.Results`."
  @type source :: %{
          text: String.t(),
          by: :code | :spec | :only_spec,
          from: mfa(),
          file: String.t() | nil,
          line: non_neg_integer()
        }

  @doc """
  Looks at all functions of some modules, private ones included. Code that a macro of another module wrote is left out.

  Options are those of `Sequent.Kept.each/4`.
  """
  @spec find(Program.t(), [module()], keyword()) :: {:ok, [t()]} | {:error, term()}
  def find(program, modules, opts \\ []) do
    functions =
      for module <- modules,
          {name, arity} <- program |> Program.functions(:new, module) |> Enum.sort(),
          function = {:new, module, name, arity},
          written?(program, function),
          Results.looks(program, function) != [],
          do: function

    work = %{
      before: fn _ -> :ok end,
      known: fn _ -> :ok end,
      ask: &possible(program, &1, &2)
    }

    with {:ok, answers} <- Kept.each(program, {:unhandled, functions}, opts, work) do
      {:ok, functions |> Enum.zip(answers) |> Enum.flat_map(&places(program, &1))}
    end
  end

  defp written?(program, function) do
    [{meta, _, _, _} | _] = Program.clauses(program, function)
    meta[:context] == nil
  end

  # -- Can it arrive? ----------------------------------------------------------------------------

  # For each place one answer for each of its results, in the order of `all/1`. They have no lines in them, so they stay right when
  # the function is only moved.
  defp possible(program, function, session) do
    looks = Results.looks(program, function)
    session = Session.forgive(session)

    case arrivals(program, function) do
      {:ok, state} ->
        Enum.map_reduce(looks, session, fn look, session ->
          Enum.map_reduce(all(look), session, &possible?(&2, state, function, look, &1))
        end)

      # Too long to be read as a whole.
      :error ->
        {for(look <- looks, do: Enum.map(all(look), fn _ -> true end)), session}
    end
  end

  defp all(look), do: look.missing ++ look.lost

  defp arrivals(program, {side, module, _, _} = function) do
    state = %{State.new(program, looks: true) | side: side, module: module}
    {arguments, state} = Enum.map_reduce(types(program, function), state, &Types.input(&2, &1))
    {allowed, state} = Call.allowed(state, function, arguments)
    {_, state} = state |> State.fact(allowed) |> Call.read(function, arguments)
    {:ok, state}
  catch
    {:sequent, :out_of_fuel} -> :error
  end

  defp types(program, {side, module, _, arity} = function) do
    case Program.signatures(program, function) do
      [{types, _, bounds}] ->
        scope = Form.scope(side, module, bounds)
        for type <- types, do: {type, scope}

      _ ->
        List.duplicate({:form, :any}, arity)
    end
  end

  defp possible?(session, _, _, _, %{by: :only_spec}), do: {true, session}

  defp possible?(session, state, {_, module, _, _}, look, result) do
    here =
      for %{module: ^module} = at <- state.equations.looks,
          at.at == {look.form, look.line},
          do: at

    if here == [] do
      # The code inside of an anonymous function is only read where that is called.
      {look.aside?, session}
    else
      Enum.reduce(here, {false, session}, fn
        _, {true, session} ->
          {true, session}

        at, {false, session} ->
          {fits, _, state} = Pattern.match_all(state, [result.shape], [at.value])
          never = Term.negate(Term.all([at.when, fits]))
          {answer, session} = Claim.holds(session, state, never, certificate: :later)
          {answer != :proved, session}
      end)
    end
  end

  # -- What is left ------------------------------------------------------------------------------

  defp places(program, {{_, module, name, arity} = function, answers}) do
    for {look, answers} <- program |> Results.looks(function) |> Enum.zip(answers),
        {missing, lost} = answers |> Enum.split(length(look.missing)),
        {kind, results} <- kinds(kept(look.missing, missing), kept(look.lost, lost)) do
      %{
        kind: kind,
        function: {module, name, arity},
        form: look.form,
        file: Program.file(program, :new, module),
        line: look.line,
        results: Enum.map(results, &source(program, &1))
      }
    end
  end

  defp kept(results, answers), do: for({result, true} <- Enum.zip(results, answers), do: result)

  defp kinds(missing, lost) do
    {promised, missing} = Enum.split_with(missing, &(&1.by == :only_spec))
    for {_, [_ | _]} = kind <- [missing: missing, promised: promised, lost: lost], do: kind
  end

  defp source(program, %{shape: shape, by: by, from: {module, _, _} = from, line: line}) do
    file = if Program.own?(program, module), do: Program.file(program, :new, module)
    %{text: Macro.to_string(shape), by: by, from: from, file: file, line: line}
  end
end
