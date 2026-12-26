defmodule Sequent.Engine do
  @moduledoc """
  Spreads questions over several engine sessions.

  Each worker owns one session and takes the next item when it is done with the last one. The
  number of workers changes how long a run takes. It never changes an answer.
  """

  alias Sequent.Engine.Certificate
  alias Sequent.Engine.Pinned
  alias Sequent.Engine.Session
  alias Sequent.Store

  @type outcome :: :proved | :open | :budget | {:rejected, String.t()} | {:failed, term()}

  @doc "Checks that both programs are installed and are the pinned builds."
  @spec ready() :: :ok | {:error, Pinned.problem()}
  def ready do
    with {:ok, _} <- Pinned.locate(:cvc5), {:ok, _} <- Pinned.locate(:ethos), do: :ok
  end

  @doc """
  Asks a question, and asks for a certificate when the engine says that it is closed.

  The answer is `:proved` only with an accepted certificate. When cvc5 closes a question but cannot write a
  proof for it, the answer is `:open`. A proof that the checker rejects is a defect, and is
  reported as such.

  A question that uses up the counted limit of the session is asked once more with ten times that limit. This is done by
  the program that writes the proof, so a success needs no further step. `retry: false` leaves it out.

  With `certificate: :later` the answer is `:proved` as soon as the engine says so. Then the caller owes a call of
  `certified?/3` before anything is built on it that is shown to anybody.

  When the session has a `Sequent.Store`, a question that was asked before is not asked again.
  """
  @spec prove(Session.t(), iodata(), keyword()) :: {outcome(), Session.t()}
  def prove(session, problem, opts \\ []) do
    later? = opts[:certificate] == :later

    case ask(session, problem, opts) do
      {:closed, session} when later? -> {:proved, session}
      {:closed, session} -> {certify(session, problem, opts, :open), session}
      {:budget, session} -> {retry(session, problem, opts), session}
      {answer, session} -> {answer, session}
    end
  end

  @doc "Is there an accepted certificate for a question that the engine closed?"
  @spec certified?(Session.t(), iodata(), keyword()) :: boolean()
  def certified?(session, problem, opts \\ []),
    do: certify(session, problem, opts, :open) == :proved

  defp retry(session, problem, opts) do
    if Keyword.get(opts, :retry, true),
      do: certify(session, problem, opts, :budget),
      else: :budget
  end

  @doc """
  Values with which a question stays open, see `Sequent.Engine.Session.values/3`. They are kept in the store like answers.
  What `more` asks for next may depend on nothing but the question and what was given before.
  """
  @spec values(Session.t(), iodata(), (Session.values() -> [String.t()])) ::
          {{:ok, Session.values()} | :none, Session.t()}
  def values(session, problem, more) do
    key = Store.key([inspect({:values, session.steps, more.(%{})}), "\n", problem])

    case Store.fetch_term(session.store, key) do
      {:ok, values} ->
        {values, session}

      :error ->
        {values, session} = Session.values(session, problem, more)
        # When the engine was stopped, the clock may have been the reason.
        if session.port, do: Store.put_term(session.store, key, values)
        {values, session}
    end
  end

  # An answer depends on the text and on the counted limit. One that came from the clock is not kept.
  defp ask(session, problem, opts) do
    steps = opts[:steps] || session.steps
    key = Store.key(["question ", Integer.to_string(steps), "\n", problem])

    case Store.fetch(session.store, key) do
      {:ok, answer} ->
        {answer, Session.counted(session, answer)}

      :error ->
        {answer, session} = Session.ask(session, problem, opts)
        if answer in [:closed, :open, :budget], do: Store.put(session.store, key, answer)
        {answer, session}
    end
  end

  defp certify(session, problem, opts, otherwise) do
    # The store is about the pinned programs.
    store = if opts[:cvc5] || opts[:ethos], do: nil, else: session.store

    key =
      Store.key([
        inspect({:certificate, opts[:steps]}),
        Store.key(problem),
        opts[:reference] || problem
      ])

    case Store.fetch(store, key) do
      {:ok, true} -> :proved
      {:ok, false} -> otherwise
      :error -> store |> check(key, problem, opts) |> result(otherwise)
    end
  end

  defp result(:accepted, _), do: :proved
  defp result({:no_proof, _}, otherwise), do: otherwise
  defp result(other, _), do: other

  # Two seconds are far from any time limit. When it took longer, "no proof" may have come from the clock.
  @surely_counted 2_000

  defp check(store, key, problem, opts) do
    {time, verdict} = :timer.tc(fn -> Certificate.check(problem, opts) end, :millisecond)

    case verdict do
      :accepted -> Store.put(store, key, true)
      {:no_proof, _} when time < @surely_counted -> Store.put(store, key, false)
      _ -> :ok
    end

    verdict
  end

  @doc """
  Applies a function to each item, with a session for each worker, and keeps the order.

  Options are those of `Sequent.Engine.Session.new/1`, and `:jobs`, the number of workers. The default is
  half of the cores.
  """
  @spec map([item], keyword(), (item, Session.t() -> {result, Session.t()})) ::
          {:ok, [result]} | {:error, Pinned.problem()}
        when item: term(), result: term()
  def map(items, opts, fun) do
    with {:ok, session} <- Session.new(opts) do
      jobs = opts |> Keyword.get(:jobs, default_jobs()) |> min(length(items)) |> max(1)
      queue = :atomics.new(1, [])
      items = List.to_tuple(items)

      results =
        1..jobs
        |> Enum.map(fn _ -> Task.async(fn -> work(items, queue, fun, session, []) end) end)
        |> Task.await_many(:infinity)
        |> Enum.concat()
        |> Enum.sort_by(&elem(&1, 0))

      {:ok, Enum.map(results, &elem(&1, 1))}
    end
  end

  @doc "The number of workers when nothing else is asked for."
  @spec default_jobs() :: pos_integer()
  def default_jobs, do: max(div(System.schedulers_online(), 2), 1)

  defp work(items, queue, fun, session, done) do
    index = :atomics.add_get(queue, 1, 1)

    if index > tuple_size(items) do
      Session.stop(session)
      done
    else
      {result, session} = fun.(elem(items, index - 1), session)
      work(items, queue, fun, session, [{index, result} | done])
    end
  end
end
