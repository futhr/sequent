defmodule Sequent.Engine do
  @moduledoc """
  Spreads questions over several engine sessions.

  Each worker owns one session and takes the next item when it is done with the last one. The
  number of workers changes how long a run takes. It never changes an answer.
  """

  alias Sequent.Engine.Certificate
  alias Sequent.Engine.Pinned
  alias Sequent.Engine.Session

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
  `certified?/2` before anything is built on it that is shown to anybody.
  """
  @spec prove(Session.t(), iodata(), keyword()) :: {outcome(), Session.t()}
  def prove(session, problem, opts \\ []) do
    later? = opts[:certificate] == :later

    case Session.ask(session, problem, opts) do
      {:closed, session} when later? -> {:proved, session}
      {:closed, session} -> {certify(problem, opts, :open), session}
      {:budget, session} -> {retry(problem, opts), session}
      {answer, session} -> {answer, session}
    end
  end

  @doc "Is there an accepted certificate for a question that the engine closed?"
  @spec certified?(iodata(), keyword()) :: boolean()
  def certified?(problem, opts \\ []), do: certify(problem, opts, :open) == :proved

  defp retry(problem, opts) do
    if Keyword.get(opts, :retry, true), do: certify(problem, opts, :budget), else: :budget
  end

  defp certify(problem, opts, otherwise) do
    case Certificate.check(problem, opts) do
      :accepted -> :proved
      {:no_proof, _} -> otherwise
      other -> other
    end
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
