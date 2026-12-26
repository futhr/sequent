defmodule Sequent.Engine.Crew do
  @moduledoc """
  Shares the work of one worker with those that have nothing to do.

  `Sequent.Engine.map/3` gives each worker one function after the other. Some functions take as long as all others together.
  Then most workers are done, and one of them still has two hundred questions. With a crew it can hand some of them on.

  How many helpers there are depends on what else is going on, so no result may depend on it. What is handed on has to be
  the same work, whoever does it and in whatever order.
  """

  alias Sequent.Engine.Session

  @enforce_keys [:busy, :jobs]
  defstruct [:busy, :jobs]

  @typedoc "The number of workers that have something to do, and how many there may be."
  @type t :: %__MODULE__{busy: :atomics.atomics_ref(), jobs: pos_integer()}

  # With fewer items than this, starting another engine takes longer than doing them.
  @fewest 6

  @doc "A crew of which so many workers have begun."
  @spec new(pos_integer(), pos_integer()) :: t()
  def new(workers, jobs) do
    busy = :atomics.new(1, [])
    :atomics.put(busy, 1, workers)
    %__MODULE__{busy: busy, jobs: jobs}
  end

  @doc "One worker has nothing to do any more."
  @spec done(t()) :: :ok
  def done(crew), do: :atomics.sub(crew.busy, 1, 1)

  @doc """
  Applies a function to each item, and keeps the order. Helpers join as soon as there are any, also in the middle of it.

  Gives `:alone` without doing anything when nobody can help now, or when there is too little to do.
  """
  @spec each(Session.t(), [item], (item, Session.t() -> {result, Session.t()})) ::
          {:ok, [result], Session.t()} | :alone
        when item: term(), result: term()
  def each(session, items, fun) do
    if length(items) >= @fewest and free(session.crew) > 0 do
      work = %{items: List.to_tuple(items), next: :atomics.new(1, []), fun: fun}
      {done, helpers, session} = own(work, session, [], [])
      all = helpers |> Task.await_many(:infinity) |> Enum.concat() |> Enum.concat(done)
      {:ok, all |> Enum.sort_by(&elem(&1, 0)) |> Enum.map(&elem(&1, 1)), session}
    else
      :alone
    end
  end

  # The share of one worker, without itself.
  defp free(nil), do: 0
  defp free(crew), do: div(crew.jobs, max(:atomics.get(crew.busy, 1), 1)) - 1

  defp own(work, session, helpers, done) do
    left = tuple_size(work.items) - :atomics.get(work.next, 1)
    more = min(free(session.crew), div(left, 2)) - length(helpers)
    new = for _ <- 1..more//1, do: Task.async(fn -> help(work, Session.fresh(session), []) end)

    case next(work, session) do
      :none -> {done, new ++ helpers, session}
      {result, session} -> own(work, session, new ++ helpers, [result | done])
    end
  end

  defp help(work, session, done) do
    case next(work, session) do
      :none ->
        Session.stop(session)
        done

      {result, session} ->
        help(work, session, [result | done])
    end
  end

  defp next(work, session) do
    at = :atomics.add_get(work.next, 1, 1)

    if at > tuple_size(work.items) do
      :none
    else
      {result, session} = work.fun.(elem(work.items, at - 1), session)
      {{at, result}, session}
    end
  end
end
