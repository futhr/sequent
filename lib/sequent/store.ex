defmodule Sequent.Store do
  @moduledoc """
  Persists solver responses and checked results between runs.

  The question text and step limit identify a solver response. The file also records
  the engine builds, proof rules and code that handled the response. A mismatch or
  an unreadable file starts a fresh store. Old entries expire after 50 unused rounds.

  `Sequent.Cache` decides when a module or function can reuse a previous result.
  """

  alias Sequent.Engine
  alias Sequent.Engine.Certificate
  alias Sequent.Engine.Command
  alias Sequent.Engine.Pinned
  alias Sequent.Engine.Session

  @enforce_keys [:table, :path, :round, :disturbed]
  defstruct [:table, :path, :round, :disturbed]

  @type t :: %__MODULE__{
          table: :ets.table(),
          path: Path.t(),
          round: pos_integer(),
          disturbed: :counters.counters_ref()
        }

  @typedoc "A digest of everything that an answer depends on."
  @type key :: binary()

  @format 1
  # An answer that was not needed in so many runs is dropped.
  @rounds 50

  @doc """
  Reads a store. The file does not have to exist.

  The store belongs to the calling process. Every process can use it.
  """
  @spec open(Path.t()) :: t()
  def open(path) do
    {round, answers} = read(path)
    table = :ets.new(__MODULE__, [:public, :set, read_concurrency: true, write_concurrency: true])
    :ets.insert(table, answers)
    %__MODULE__{table: table, path: path, round: round + 1, disturbed: :counters.new(1, [])}
  end

  defp read(path) do
    {:ok, text} = File.read(path)
    {@format, belongs_to, round, answers} = :erlang.binary_to_term(text, [:safe])
    if belongs_to == belongs_to() and is_integer(round), do: {round, answers}, else: {0, []}
  rescue
    # There is none, or it cannot be read. Then everything is asked again.
    _ in [ArgumentError, MatchError] -> {0, []}
  end

  @doc "The digest under which an answer is kept."
  @spec key(iodata()) :: key()
  def key(parts), do: :crypto.hash(:sha256, parts)

  @doc "Looks an answer up. Without a store there never is one."
  @spec fetch(t() | nil, key()) :: {:ok, term()} | :error
  def fetch(nil, _), do: :error

  def fetch(store, key) do
    case :ets.lookup(store.table, key) do
      [{_, answer, round}] ->
        if round != store.round, do: :ets.update_element(store.table, key, {3, store.round})
        {:ok, answer}

      [] ->
        :error
    end
  end

  @doc "Keeps an answer."
  @spec put(t() | nil, key(), term()) :: :ok
  def put(nil, _, _), do: :ok

  def put(store, key, answer) do
    :ets.insert(store.table, {key, answer, store.round})
    :ok
  end

  @doc "Counts that the clock or a failure had a say in some answer of this run, see `Sequent.Engine.Session.disturb/1`."
  @spec disturb(t() | nil) :: :ok
  def disturb(nil), do: :ok
  def disturb(store), do: :counters.add(store.disturbed, 1, 1)

  @doc "How often that was so in this run."
  @spec disturbed(t() | nil) :: non_neg_integer()
  def disturbed(nil), do: 0
  def disturbed(store), do: :counters.get(store.disturbed, 1)

  @doc "Looks up something that `put_term/3` kept."
  @spec fetch_term(t() | nil, key()) :: {:ok, term()} | :error
  def fetch_term(store, key) do
    with {:ok, text} <- fetch(store, key), do: {:ok, :erlang.binary_to_term(text)}
  end

  @doc "Keeps any term. It is taken apart only when somebody asks for it."
  @spec put_term(t() | nil, key(), term()) :: :ok
  def put_term(nil, _, _), do: :ok
  def put_term(store, key, term), do: put(store, key, :erlang.term_to_binary(term))

  @doc """
  Writes the store to its file.

  What another run has written there in the meantime is kept too. The new file takes the place of the old one in a single
  step, so a run that is stopped here leaves a whole one behind.
  """
  @spec save(t()) :: :ok | {:error, File.posix()}
  def save(store) do
    {_, others} = read(store.path)
    rows = Map.new(others ++ :ets.tab2list(store.table), &{elem(&1, 0), &1})
    needed = for {_, {_, _, round} = row} <- rows, store.round - round < @rounds, do: row
    text = :erlang.term_to_binary({@format, belongs_to(), store.round, needed}, compressed: 1)
    beside = "#{store.path}.#{System.pid()}"

    with :ok <- File.mkdir_p(Path.dirname(store.path)),
         :ok <- File.write(beside, text),
         do: File.rename(beside, store.path)
  end

  # What gives the answers: both programs, the rules of the checker, and the code that asks and that reads the replies.
  defp belongs_to do
    programs =
      with {:ok, target} <- Pinned.target() do
        for program <- Pinned.programs(), do: Pinned.release(program, target).digest
      end

    code =
      for module <- [__MODULE__, Engine, Session, Certificate, Command],
          do: module.module_info(:md5)

    key(:erlang.term_to_binary({programs, Certificate.rules_digest(), code}))
  end
end
