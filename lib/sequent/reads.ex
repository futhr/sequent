defmodule Sequent.Reads do
  @moduledoc """
  Notes what was looked at while an answer was found.

  An answer about a function depends on what was read for it, and on nothing else: the code of some functions, some `@spec`s
  and types, and some things that are not there. `Sequent.Program` notes each of them here when it is asked for it. When all
  of them are the same in a later run, the answer is too. `Sequent.Kept` uses that.

  The notes belong to the process that looks for the answer. Any part of the search can ask the program for something, also in
  code that was handed to it, so the notes do not travel as an argument.
  """

  @typedoc """
  What was looked at, always in some module:

    * `:clauses`, `:defined`, `:public` and `:spec` - the code of a function, whether there is any, whether it is public, and its
      `@spec`;
    * `:contracts` - what was written for a function or a law;
    * `:type` - a type;
    * `:file` and `:all` - the name of the source file, and everything in the module. The name does not matter;
    * `:own` - whether the module belongs to the project;
    * `:with_public` - which modules have a public function of this name, and `:project` - everything in the project. The
      module does not matter for these.
  """
  @type read :: {kind(), module() | nil, {atom(), arity()} | nil}
  @type kind ::
          :clauses
          | :defined
          | :public
          | :spec
          | :contracts
          | :type
          | :file
          | :all
          | :own
          | :with_public
          | :project

  @typedoc """
  A read, or

    * `{:remembered, key}` - a result that is remembered in the program, with reads of its own;
    * `{:ensured, function}` - whether this function is known to keep its `@ensures`;
    * `:ran` - that code of the project was run;
    * `:unknown` - something that cannot be looked up again.
  """
  @type note :: read() | {:remembered, term()} | {:ensured, term()} | :ran | :unknown

  @type t :: %{note() => true}

  @doc """
  Runs a function and gives what was noted meanwhile. Notes that are being collected around it do not get these.

      iex> Sequent.Reads.collect(fn -> Sequent.Reads.note({:file, Shop, nil}) end)
      {:ok, %{{:file, Shop, nil} => true}}
  """
  @spec collect((-> result)) :: {result, t()} when result: term()
  def collect(fun) do
    around = Process.put(__MODULE__, %{})

    try do
      fun.()
    catch
      # Whoever catches this has looked at the same things.
      kind, reason ->
        for {note, true} <- stop(around), do: note(note)
        :erlang.raise(kind, reason, __STACKTRACE__)
    else
      result -> {result, stop(around)}
    end
  end

  defp stop(nil), do: Process.delete(__MODULE__)
  defp stop(around), do: Process.put(__MODULE__, around)

  @doc "Notes something. When nobody collects notes, this does nothing."
  @spec note(note()) :: :ok
  def note(note) do
    case Process.get(__MODULE__) do
      nil -> :ok
      %{^note => true} -> :ok
      notes -> Process.put(__MODULE__, Map.put(notes, note, true))
    end

    :ok
  end
end
