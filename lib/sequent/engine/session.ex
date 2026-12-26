defmodule Sequent.Engine.Session do
  @moduledoc """
  A long-lived cvc5 process that answers one question after another.

  Starting cvc5 takes longer than most questions, so a session is reused. Reuse must not change an
  answer or mix two answers up. Four rules see to that:

    * every reply ends with a tag that belongs to its question;
    * the engine forgets everything between two questions;
    * a counted limit decides when to give up, so a busy machine gives the same answer;
    * after a time-out, a crash or a reply that is not understood, the process is killed and never
      used again. The next question starts a new one.

  A session belongs to the process that started it. If that process or the whole VM dies, the engine
  sees its input close, and ends after at most one time limit.
  """

  alias Sequent.Engine.Command
  alias Sequent.Engine.Crew
  alias Sequent.Engine.Pinned
  alias Sequent.Engine.Reply
  alias Sequent.Store

  @enforce_keys [:path, :steps, :guard]
  defstruct [
    :path,
    :steps,
    :guard,
    :port,
    :monitor,
    :store,
    :crew,
    ahead: %{},
    asked: 0,
    exhausted: 0,
    sent: 0,
    trouble: nil,
    disturbed: false
  ]

  @type t :: %__MODULE__{
          path: Path.t(),
          steps: pos_integer(),
          guard: pos_integer(),
          port: port() | nil,
          monitor: reference() | nil,
          store: Store.t() | nil,
          crew: Crew.t() | nil,
          ahead: %{Store.key() => answer()},
          asked: non_neg_integer(),
          exhausted: non_neg_integer(),
          sent: non_neg_integer(),
          trouble: trouble() | nil,
          disturbed: boolean()
        }

  @typedoc "Why a question has no answer, although there may be one."
  @type trouble :: :budget | {:failed, term()} | {:rejected, String.t()}

  @doc "A session like this one for a helper, with an engine of its own and without helpers."
  @spec fresh(t()) :: t()
  def fresh(session),
    do: %{session | port: nil, monitor: nil, crew: nil, ahead: %{}, asked: 0, exhausted: 0}

  @doc """
  Starts counting again how many questions reached the counted limit. The count is in `exhausted`, and the caller decides
  when it is enough.
  """
  @spec forgive(t()) :: t()
  def forgive(session), do: %{session | exhausted: 0}

  @doc "Starts counting again at one, so that no question gets a second attempt with more steps."
  @spec sparing(t()) :: t()
  def sparing(session), do: %{session | exhausted: 1}

  @doc """
  Notes what came out for a question. When nothing is found in the end, `trouble` says whether that may be the reason: the worst
  of what was noted since `calm/1`. A used up limit is the least of it, then comes the clock, and then an engine or a checker that
  did not do its work.

      iex> {:ok, session} = Sequent.Engine.Session.new(path: "/usr/bin/false")
      iex> outcomes = [:proved, {:failed, :timeout}, :budget, :open]
      iex> noted = Enum.reduce(outcomes, session, &Sequent.Engine.Session.note(&2, &1))
      iex> {noted.trouble, noted.disturbed, Sequent.Engine.Session.calm(noted).trouble}
      {{:failed, :timeout}, true, nil}
  """
  @spec note(t(), :proved | :open | trouble()) :: t()
  def note(session, outcome) when outcome in [:proved, :open], do: session
  def note(session, :budget), do: %{session | trouble: session.trouble || :budget}

  def note(session, outcome) do
    worse? = session.trouble in [nil, :budget, {:failed, :timeout}]
    disturb(if worse?, do: %{session | trouble: outcome}, else: session)
  end

  @doc """
  Notes that the clock or a failure had a say in what was found. That is never wrong, but another run may find more. So nobody
  should keep it for later.
  """
  @spec disturb(t()) :: t()
  def disturb(session) do
    Store.disturb(session.store)
    %{session | disturbed: true}
  end

  @doc "Forgets what was noted."
  @spec calm(t()) :: t()
  def calm(session), do: %{session | trouble: nil, disturbed: false}

  @typedoc """
  What the engine said about a question.

    * `:closed` - the negated goal has no model, so the goal holds. It still needs a certificate.
    * `:open` - it may not hold.
    * `:budget` - the counted limit was reached.
    * `{:failed, reason}` - no answer. This is never evidence of anything.
  """
  @type answer :: :closed | :open | :budget | {:failed, failure()}
  @type failure ::
          :timeout
          | :expired
          | {:start, atom()}
          | {:exit, non_neg_integer() | :gone, binary()}
          | {:reply, binary()}

  @typedoc "What the engine gave for some terms, by the text of the term."
  @type values :: %{String.t() => Reply.value()}

  @most_rounds 5
  @default_steps 200_000
  @default_guard 10_000
  # The engine gets this much longer to notice its own limit before it is killed from outside.
  @longest_grace 2_000

  @doc """
  Prepares a session. The engine itself starts with the first question.

  Options:

    * `:steps` - counted limit for each question, #{@default_steps} by default;
    * `:guard` - time limit for each question in milliseconds, #{@default_guard} by default. It exists
      only for an engine that is stuck;
    * `:store` - a `Sequent.Store` with answers from earlier runs. `Sequent.Engine` uses it;
    * `:path` - another program, for tests.
  """
  @spec new(keyword()) :: {:ok, t()} | {:error, Pinned.problem()}
  def new(opts \\ []) do
    located = if path = opts[:path], do: {:ok, path}, else: Pinned.locate(:cvc5)

    with {:ok, path} <- located do
      steps = Keyword.get(opts, :steps, @default_steps)

      {:ok,
       %__MODULE__{
         path: path,
         steps: steps,
         guard: Keyword.get(opts, :guard, @default_guard),
         store: opts[:store]
       }}
    end
  end

  @doc """
  Asks one question: a complete problem that ends with a single `(check-sat)`.

  `:deadline`, in monotonic milliseconds, refuses a question whose time has already passed. `:steps` is the counted limit
  for this question, when it is not that of the session.
  """
  @spec ask(t(), iodata(), keyword()) :: {answer(), t()}
  def ask(session, problem, opts \\ []) do
    if expired?(opts[:deadline]) do
      {{:failed, :expired}, session}
    else
      case started(session) do
        {:ok, session} -> ask_started(session, problem, opts[:steps])
        {:error, reason} -> {{:failed, reason}, session}
      end
    end
  end

  defp ask_started(session, problem, steps) do
    tag = "sequent-#{session.sent}"
    deadline = Command.deadline(session.guard + min(session.guard, @longest_grace) + 100)

    session.port
    |> send_and_wait([limit(steps), problem, "\n(echo \"", tag, "\")\n"], tag, deadline)
    |> interpret(session, deadline)
  end

  @doc """
  Asks a question, and when it stays open, asks for values with which it is open.

  `more` gets the values that are known, by the text that was asked for, and gives the texts to ask for next. It is
  called until it gives none, or five times.

  Such values are a hint and no evidence, because the engine knows less than the VM. With `:none` there are none.
  """
  @spec values(t(), iodata(), (values() -> [String.t()])) :: {{:ok, values()} | :none, t()}
  def values(session, problem, more) do
    case started(session) do
      {:ok, session} -> values_from(session, problem, more)
      {:error, _} -> {:none, disturb(session)}
    end
  end

  defp values_from(session, problem, more) do
    tag = "sequent-#{session.sent}"
    deadline = Command.deadline(session.guard + min(session.guard, @longest_grace) + 100)
    text = ["(set-option :produce-models true)\n", problem, "\n(echo \"", tag, "\")\n"]

    case send_and_wait(session.port, text, tag, deadline) do
      {:ok, reply} when reply in ["sat", "unknown"] ->
        ask_values(session, more, %{}, {deadline, @most_rounds})

      {:ok, "unsat"} ->
        {:none, reset(session)}

      _ ->
        {:none, session |> stop() |> disturb()}
    end
  end

  defp ask_values(session, more, known, {deadline, rounds}) do
    texts = if rounds > 0, do: more.(known), else: []

    if texts == [] do
      {{:ok, known}, reset(session)}
    else
      tag = "sequent-#{session.sent}-values-#{rounds}"
      question = ["(get-value (", Enum.intersperse(texts, " "), "))\n(echo \"", tag, "\")\n"]

      with {:ok, reply} <- send_and_wait(session.port, question, tag, deadline),
           {:ok, values} <- Reply.values(reply, length(texts)) do
        known = texts |> Enum.zip(values) |> Enum.into(known)
        ask_values(session, more, known, {deadline, rounds - 1})
      else
        _ -> {:none, session |> stop() |> disturb()}
      end
    end
  end

  defp limit(nil), do: []
  defp limit(steps), do: ["(set-option :rlimit-per ", Integer.to_string(steps), ")\n"]

  @doc "Counts a question that was answered without the engine, as if it had been asked."
  @spec counted(t(), :closed | :open | :budget) :: t()
  def counted(session, :budget),
    do: %{session | asked: session.asked + 1, exhausted: session.exhausted + 1}

  def counted(session, _), do: %{session | asked: session.asked + 1}

  @doc "Ends the engine. The session can still be used, and starts a new one."
  @spec stop(t()) :: t()
  def stop(%__MODULE__{port: nil} = session), do: session

  def stop(session) do
    Command.kill(session.port)
    Port.demonitor(session.monitor, [:flush])
    %{session | port: nil, monitor: nil}
  end

  defp expired?(nil), do: false
  defp expired?(deadline), do: Command.remaining(deadline) == 0

  defp started(%__MODULE__{port: nil} = session) do
    with {:ok, port} <- Command.open(session.path, arguments(session)),
         do: started(%{session | port: port, monitor: Command.detach(port)})
  end

  # `sent` only makes the tags differ. `asked` also counts answers that came from elsewhere.
  defp started(session),
    do: {:ok, %{session | asked: session.asked + 1, sent: session.sent + 1}}

  defp arguments(session) do
    # The last one: a value that occurs twice is written twice, and not given a name.
    ~w[--incremental --lang=smt2 --quiet --arrays-exp --dag-thresh=0] ++
      ["--rlimit-per=#{session.steps}", "--tlimit-per=#{session.guard}"]
  end

  defp interpret({:ok, "unsat"}, session, _), do: {:closed, reset(session)}
  defp interpret({:ok, "sat"}, session, _), do: {:open, reset(session)}

  defp interpret({:ok, "unknown"}, session, deadline) do
    tag = "sequent-#{session.sent}-reason"
    question = ["(get-info :reason-unknown)\n(echo \"", tag, "\")\n"]

    case send_and_wait(session.port, question, tag, deadline) do
      {:ok, "(:reason-unknown incomplete)"} ->
        {:open, reset(session)}

      {:ok, "(:reason-unknown resourceout)"} ->
        {:budget, reset(%{session | exhausted: session.exhausted + 1})}

      {:ok, "(:reason-unknown timeout)"} ->
        {{:failed, :timeout}, stop(session)}

      {:ok, other} ->
        {{:failed, {:reply, other}}, stop(session)}

      {:error, failure} ->
        {{:failed, failure}, stop(session)}
    end
  end

  defp interpret({:ok, reply}, session, _), do: {{:failed, {:reply, reply}}, stop(session)}
  defp interpret({:error, failure}, session, _), do: {{:failed, failure}, stop(session)}

  defp reset(session) do
    command(session.port, "(reset)\n")
    session
  end

  defp send_and_wait(port, text, tag, deadline) do
    command(port, text)
    wait(port, "", tag, deadline)
  end

  # A program that has just ended closes its port, and the exit status tells why.
  defp command(port, text) do
    Port.command(port, text)
  rescue
    ArgumentError -> false
  end

  # The reply is everything before the tag. Anything after it means that the order was lost.
  defp wait(port, reply, tag, deadline) do
    receive do
      {^port, {:data, data}} -> reply |> Kernel.<>(data) |> split(port, tag, deadline)
      {^port, {:exit_status, status}} -> {:error, {:exit, status, String.trim(reply)}}
      # It ended while the question was written. Then there is no exit status.
      {:DOWN, _, :port, ^port, _} -> {:error, {:exit, :gone, String.trim(reply)}}
    after
      Command.remaining(deadline) -> {:error, :timeout}
    end
  end

  defp split(reply, port, tag, deadline) do
    case String.split(reply, "\"#{tag}\"\n") do
      [answer, ""] -> {:ok, String.trim(answer)}
      [_] -> wait(port, reply, tag, deadline)
      _ -> {:error, {:reply, reply}}
    end
  end
end
