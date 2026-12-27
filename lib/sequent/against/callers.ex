defmodule Sequent.Against.Callers do
  @moduledoc """
  Checks whether callers can observe a change to a private function.

  A private function may change for inputs that nobody gives it. All its callers are in the same module, so they can be
  looked at. Each is compared with the code of both versions of the private function read in place. If every caller
  behaves as before, the edit changes nothing that anyone can see.

  A caller that is private itself, and does not behave as before, is treated in the same way: its own callers are
  looked at next.
  """

  alias Sequent.Against.Comparison
  alias Sequent.Answer
  alias Sequent.Calls
  alias Sequent.Engine
  alias Sequent.Engine.Session
  alias Sequent.Program

  @typedoc """
  What was found:

    * `cleared` - private functions whose callers all behave as before;
    * `same` - callers that were compared and behave as before for every input;
    * `exposed` - public functions that call an open one, and could not be shown to behave as before.
  """
  @type result :: %{cleared: MapSet.t(mfa()), same: %{mfa() => Answer.t()}, exposed: [mfa()]}

  # A change that reaches more than this is not harmless in any useful sense.
  @most_rounds 6
  @most_callers 60

  @doc """
  Looks at the callers of private functions that are not known to be the same.

  `same` holds the edited functions that behave as before for every input. Options are those of `Sequent.Engine.map/3`.
  """
  @spec check(Program.t(), [mfa()], MapSet.t(mfa()), keyword()) ::
          {:ok, result()} | {:error, term()}
  def check(program, not_same, same, opts) do
    case Enum.filter(not_same, &private?(program, &1)) do
      [] ->
        {:ok, %{cleared: MapSet.new(), same: %{}, exposed: []}}

      open ->
        search = %{
          program: program,
          callers: callers(program, open),
          open: MapSet.new(open),
          same: same,
          proved: %{},
          exposed: MapSet.new()
        }

        with {:ok, search} <- rounds(search, opts, @most_rounds), do: {:ok, result(search)}
    end
  end

  # -- Who calls whom ----------------------------------------------------------------------------

  # The callers of every function in these modules, in either version.
  defp callers(program, functions) do
    modules = functions |> Enum.map(&elem(&1, 0)) |> Enum.uniq()

    calls =
      for module <- modules,
          side <- [:new, :old],
          {name, arity} <- Program.functions(program, side, module),
          called <- Calls.of(program, {side, module, name, arity}) || [],
          called != {module, name, arity},
          do: {called, {module, name, arity}}

    calls |> Enum.uniq() |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
  end

  # -- Going up ----------------------------------------------------------------------------------

  defp rounds(search, _, 0), do: {:ok, give_up(search)}

  defp rounds(search, opts, left) do
    search = search |> through_one_sided() |> drop_unsupported()

    case next(search) do
      [] ->
        {:ok, search}

      callers when length(callers) > @most_callers ->
        {:ok, give_up(search)}

      callers ->
        with {:ok, answers} <- Engine.map(callers, opts, &compare(search, &1, &2)),
             do: answers |> Enum.reduce(search, &note/2) |> rounds(opts, left - 1)
    end
  end

  defp next(search) do
    for function <- search.open,
        caller <- search.callers[function] || [],
        caller not in search.open and caller not in search.same and caller not in search.exposed,
        not is_map_key(search.proved, caller),
        in_both?(search.program, caller),
        uniq: true,
        do: caller
  end

  # What is not looked at any more counts as not shown.
  defp give_up(search),
    do: %{search | exposed: MapSet.union(search.exposed, MapSet.new(next(search)))}

  # A private function that only one version has is always read in place, so its callers matter too.
  defp through_one_sided(search) do
    more =
      for function <- search.open,
          caller <- search.callers[function] || [],
          caller not in search.open,
          not in_both?(search.program, caller),
          private?(search.program, caller),
          do: caller

    if more == [],
      do: search,
      else: through_one_sided(%{search | open: MapSet.union(search.open, MapSet.new(more))})
  end

  # A proof that leans on a function that turned out to be open has to be looked for again, with that one read in place.
  defp drop_unsupported(search) do
    supported =
      Map.reject(search.proved, fn {_, answer} ->
        Enum.any?(leans_on(answer), &(&1 in search.open))
      end)

    %{search | proved: supported}
  end

  defp compare(search, function, session) do
    ways =
      for read_packages <- [false, true],
          do: %{
            inputs: :any,
            assume: {:except, search.open},
            trust_specs: false,
            read_packages: read_packages,
            look_below: false
          }

    Enum.reduce_while(ways, {nil, Session.forgive(session)}, fn way, {_, session} ->
      {answer, session} = Comparison.compare(search.program, function, way, session)
      next = if proved?(answer) or Comparison.given_up?(session), do: :halt, else: :cont
      {next, {answer, session}}
    end)
  end

  defp note(%{claim: {_, function}} = answer, search) do
    cond do
      proved?(answer) -> put_in(search.proved[function], answer)
      private?(search.program, function) -> %{search | open: MapSet.put(search.open, function)}
      true -> %{search | exposed: MapSet.put(search.exposed, function)}
    end
  end

  # -- What follows ------------------------------------------------------------------------------

  defp result(search) do
    same = supported(search, search.proved)
    good = same |> Map.keys() |> MapSet.new() |> MapSet.union(search.same)
    cleared = cleared(search, good, search.open)

    # What only served as a step is of no interest.
    exposed = Enum.sort(search.exposed) ++ Enum.sort(Map.keys(search.proved) -- Map.keys(same))

    %{
      cleared: cleared,
      same:
        Map.new(same, fn {function, answer} ->
          {function, %{answer | verdict: :proved, assumptions: []}}
        end),
      exposed: exposed
    }
  end

  # The largest set of proofs that lean only on each other, and on functions that are the same.
  defp supported(search, proofs) do
    held =
      Map.filter(proofs, fn {_, answer} ->
        answer |> leans_on() |> Enum.all?(&holds?(search, proofs, &1))
      end)

    if map_size(held) == map_size(proofs), do: held, else: supported(search, held)
  end

  # A function that was neither edited nor compared is as good as the changed ones that it leads to.
  defp holds?(search, proofs, function) do
    known? = &(is_map_key(proofs, &1) or &1 in search.same)

    known?.(function) or
      Enum.all?(
        Comparison.changed_below(search.program, function),
        &(&1 != function and known?.(&1))
      )
  end

  # The largest set of open functions that are called only by good ones and by each other.
  # One without any caller is left alone: something calls it that is not in the code, such as `@on_load`.
  defp cleared(search, good, functions) do
    fine? = fn caller ->
      caller in good or caller in functions or
        (not in_both?(search.program, caller) and not private?(search.program, caller))
    end

    called? = &match?([_ | _], search.callers[&1])

    held =
      functions
      |> Enum.filter(&(called?.(&1) and Enum.all?(search.callers[&1], fine?)))
      |> MapSet.new()

    if MapSet.size(held) == MapSet.size(functions), do: held, else: cleared(search, good, held)
  end

  defp leans_on(answer), do: for({:same, function} <- answer.assumptions, do: function)
  defp proved?(answer), do: answer.verdict in [:proved, :proved_if]

  defp in_both?(program, {module, name, arity}),
    do: Enum.all?([:new, :old], &Program.defined?(program, {&1, module, name, arity}))

  @doc "Is the function private in every version that has it?"
  @spec private?(Program.t(), mfa()) :: boolean()
  def private?(program, {module, name, arity}) do
    not Enum.any?([:new, :old], fn side ->
      Program.problem(program, side, module) != :not_in_version and
        MapSet.member?(Program.exports(program, side, module), {name, arity})
    end)
  end
end
