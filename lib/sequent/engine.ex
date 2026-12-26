defmodule Sequent.Engine do
  @moduledoc """
  Spreads questions over several engine sessions.

  Each worker owns one session and takes the next item when it is done with the last one. The
  number of workers changes how long a run takes. It never changes an answer.
  """

  alias Sequent.Engine.Certificate
  alias Sequent.Engine.Crew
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
  `certified/3` before anything is built on it that is shown to anybody.

  When the session has a `Sequent.Store`, a question that was asked before is not asked again.
  """
  @spec prove(Session.t(), iodata(), keyword()) :: {outcome(), Session.t()}
  def prove(session, problem, opts \\ []) do
    later? = opts[:certificate] == :later

    case ask(session, problem, opts) do
      {:closed, session} when later? -> {:proved, session}
      {:closed, session} -> session |> certify(problem, opts, :open) |> noted(session)
      {:budget, session} -> retry(session, problem, opts)
      {answer, session} -> noted(answer, session)
    end
  end

  # The caller knows whether a question that used up its limit was one that matters.
  defp noted(:budget, session), do: {:budget, session}
  defp noted(outcome, session), do: {outcome, Session.note(session, outcome)}

  @doc "`:proved` if there is an accepted certificate for a question that the engine closed. Otherwise this says why there is none."
  @spec certified(Session.t(), iodata(), keyword()) :: outcome()
  def certified(session, problem, opts \\ []), do: certify(session, problem, opts, :open)

  defp retry(session, problem, opts) do
    if Keyword.get(opts, :retry, true) do
      case certify(session, problem, opts, :budget) do
        # It used up its counted limit before, and that is the answer.
        {:failed, :timeout} -> {:budget, Session.disturb(session)}
        outcome -> noted(outcome, session)
      end
    else
      {:budget, session}
    end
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

  # So many questions that ran out of steps are enough. What comes after them is mostly not asked.
  @enough 3

  @doc """
  Asks many questions before anybody needs the answers, together with workers that have nothing to do.

  For each item `texts` gives a result, and the questions that belong to it. They are asked until one of them is closed. The
  answers are only put aside. When `prove/3` is called with such a question it finds the answer there, and everything
  else goes on as if it had been asked just then.

  Gives the results, or `nil` when there is nobody to help. Then nothing was asked.
  """
  @spec ahead(Session.t(), [item], (item -> {result, [iodata()]})) ::
          {[result] | nil, Session.t()}
        when item: term(), result: term()
  def ahead(session, items, texts) do
    exhausted = :atomics.new(1, [])

    ask = fn item, session ->
      {result, texts} = texts.(item)
      {answers, session} = until_closed(texts, session, exhausted, [])
      {{result, answers}, session}
    end

    case Crew.each(session, items, ask) do
      {:ok, done, asked} ->
        {results, answers} = Enum.unzip(done)
        # The questions are counted when somebody needs them.
        counts = Map.take(session, [:asked, :exhausted])
        ahead = answers |> Enum.concat() |> Map.new()
        {results, asked |> Map.merge(counts) |> Map.put(:ahead, ahead)}

      :alone ->
        {nil, session}
    end
  end

  defp until_closed([], session, _, done), do: {done, session}

  defp until_closed([text | rest], session, exhausted, done) do
    if :atomics.get(exhausted, 1) >= @enough do
      {done, session}
    else
      {answer, session} = ask(session, text, [])
      if answer == :budget, do: :atomics.add(exhausted, 1, 1)
      done = [{question_key(session, text, []), answer} | done]

      if answer == :closed,
        do: {done, session},
        else: until_closed(rest, session, exhausted, done)
    end
  end

  @doc "Runs a function for each item, together with workers that have nothing to do. It must not ask the engine."
  @spec each(Session.t(), [item], (item -> result)) :: [result] when item: term(), result: term()
  def each(session, items, fun) do
    case Crew.each(session, items, &{fun.(&1), &2}) do
      {:ok, results, _} -> results
      :alone -> Enum.map(items, fun)
    end
  end

  # An answer depends on the text and on the counted limit.
  defp question_key(session, problem, opts) do
    steps = opts[:steps] || session.steps
    Store.key(["question ", Integer.to_string(steps), "\n", problem])
  end

  # An answer that came from the clock is not kept.
  defp ask(session, problem, opts) do
    key = question_key(session, problem, opts)

    with :error <- Map.fetch(session.ahead, key), :error <- Store.fetch(session.store, key) do
      {answer, session} = Session.ask(session, problem, opts)
      if answer in [:closed, :open, :budget], do: Store.put(session.store, key, answer)
      {answer, session}
    else
      {:ok, answer} -> {answer, Session.counted(session, answer)}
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
      {:ok, :open} -> :open
      {:ok, false} -> otherwise
      :error -> store |> check(key, problem, opts) |> result(otherwise)
    end
  end

  defp result(:accepted, _), do: :proved
  # With more steps there is an answer, and it is not the one that was hoped for.
  defp result({:no_proof, "sat"}, _), do: :open
  defp result({:no_proof, _}, otherwise), do: otherwise
  defp result(other, _), do: other

  defp check(store, key, problem, opts) do
    verdict = Certificate.check(problem, opts)

    case verdict do
      :accepted -> Store.put(store, key, true)
      {:no_proof, "sat"} -> Store.put(store, key, :open)
      {:no_proof, _} -> Store.put(store, key, false)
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
      most = max(Keyword.get(opts, :jobs, default_jobs()), 1)
      jobs = most |> min(length(items)) |> max(1)
      session = %{session | crew: Crew.new(jobs, most)}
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
      Crew.done(session.crew)
      Session.stop(session)
      done
    else
      {result, session} = fun.(elem(items, index - 1), session)
      work(items, queue, fun, session, [{index, result} | done])
    end
  end
end
