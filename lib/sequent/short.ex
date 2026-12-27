defmodule Sequent.Short do
  @moduledoc """
  Checks a claim for lists up to a fixed length when the general proof stays open.

  A loop is hard because nobody says how often it goes round. For a list of three elements it goes round three times, and then a claim
  about it is as simple as one without a loop. The elements stay unknown. So this looks at all lists of up to a few elements, with
  anything in them, and it does not care how the loops are written.

  That is no proof of the claim, which stays open. But it is much more than some thousand random lists. And when it fails, the
  engine has a list at hand for which it does, with exactly the values that matter. Whether the real code fails for it too is seen
  by running it.
  """

  alias Sequent.Candidate
  alias Sequent.Claim
  alias Sequent.Engine.Session
  alias Sequent.Goal
  alias Sequent.Induction
  alias Sequent.Program
  alias Sequent.State
  alias Sequent.Term
  alias Sequent.Types.Form
  alias Sequent.Value

  # With more lists there are more ways to combine their lengths, so they stay shorter.
  @longest %{1 => 4, 2 => 3, 3 => 2}
  # Less says nothing about a loop.
  @shortest 2
  # What is not seen at once is not worth a wait here.
  @steps 50_000
  @fuel 20_000

  @typedoc """
  The claim holds when none of the lists has more than `up_to` elements. `inputs` are arguments for which it could fail with one
  element more.
  """
  @type found :: %{up_to: pos_integer() | nil, inputs: [[term()]]}

  @doc """
  Looks at short lists, and stops at the first length for which there is no proof.

  Nothing is taken for granted: no `@spec`, no contract and no ending. Options are those of `Sequent.State.new/2`.
  """
  @spec look(Program.t(), Goal.t(), Session.t(), keyword()) :: {found(), Session.t()}
  def look(program, goal, session, opts \\ []) do
    context = %{program: program, goal: goal, opts: opts, lists: lists(program, goal, opts)}
    nothing = %{up_to: nil, inputs: []}

    case Map.fetch(@longest, map_size(context.lists)) do
      {:ok, longest} -> up_to(context, 0, longest, nothing, session)
      :error -> {nothing, session}
    end
  catch
    {:sequent, :out_of_fuel} -> {%{up_to: nil, inputs: []}, session}
  end

  defp up_to(_, length, longest, found, session) when length > longest, do: {found, session}

  defp up_to(context, length, longest, found, session) do
    {outcome, session} =
      Enum.reduce_while(lengths(context.lists, length), {:holds, session}, fn lengths,
                                                                              {_, session} ->
        case holds?(context, lengths, session) do
          {:holds, session} -> {:cont, {:holds, session}}
          other -> {:halt, other}
        end
      end)

    case outcome do
      :holds ->
        found = if length >= @shortest, do: %{found | up_to: length}, else: found
        up_to(context, length + 1, longest, found, session)

      {:open, inputs} ->
        {%{found | inputs: inputs}, session}
    end
  end

  # All ways to give each list a length, where the longest has exactly this one. The shorter ones were looked at before.
  defp lengths(lists, longest) do
    lists
    |> Enum.sort()
    |> Enum.reduce([%{}], fn {at, %{least: least}}, all ->
      for lengths <- all, length <- least..longest//1, do: Map.put(lengths, at, length)
    end)
    |> Enum.filter(fn lengths -> lengths |> Map.values() |> Enum.max() == longest end)
  end

  defp holds?(%{goal: goal} = context, lengths, session) do
    {variables, state} = start(context, lengths)
    {reading, state} = Goal.question(state, goal, variables)
    claim = Term.any([Term.negate(reading.given), Term.all([reading.returns, reading.holds])])

    case Claim.holds(session, state, claim, steps: @steps) do
      {:proved, session} ->
        {:holds, session}

      {_, session} ->
        {inputs, session} =
          Candidate.find(session, state, parts(context, variables), Term.negate(claim), 1)

        {{:open, Enum.map(inputs, &whole(&1, goal.types, lengths))}, session}
    end
  end

  # The engine is asked for each element, because the claim may say nothing about the list as a whole.
  defp parts(context, variables) do
    variables
    |> Enum.zip(context.goal.types)
    |> Enum.with_index()
    |> Enum.flat_map(fn {{variable, type}, at} ->
      case context.lists do
        %{^at => %{element: element}} -> for part <- Value.elements(variable), do: {part, element}
        _ -> [{variable, type}]
      end
    end)
  end

  defp whole(parts, types, lengths) do
    {arguments, []} =
      types
      |> Enum.with_index()
      |> Enum.map_reduce(parts, fn
        {_, at}, [_ | _] = parts when not is_map_key(lengths, at) ->
          {hd(parts), tl(parts)}

        {_, at}, parts ->
          Enum.split(parts, lengths[at])
      end)

    arguments
  end

  defp start(context, lengths) do
    lists = Map.new(lengths, fn {at, length} -> {at, {context.lists[at].element, length}} end)
    settings = [equations: true, fuel: @fuel] ++ context.opts
    context.program |> State.new(settings) |> Goal.variables(context.goal, lists)
  end

  # Where the lists are, with the type of what is in them. A variable of which nothing is said is taken for a list when a loop goes
  # through it like one. For any other variable both sides of the claim would raise, and that would be true and mean nothing.
  defp lists(program, goal, opts) do
    lists = Induction.lists(program, goal, opts)

    for {type, at} <- Enum.with_index(goal.types),
        list = list(Form.of(program, type), at in lists),
        into: %{},
        do: {at, list}
  end

  defp list({:list, element, not_empty?}, _),
    do: %{element: element, least: if(not_empty?, do: 1, else: 0)}

  defp list(:any, true), do: %{element: {:form, :any}, least: 0}
  defp list(_, _), do: nil
end
