defmodule Sequent.Kept do
  @moduledoc """
  Gives the answers of an earlier run for modules about which nothing can have changed, and has the others answered.

  `Sequent.Index` decides which those are. An answer with the verdict `:aborted` is never kept, because it says nothing about
  the code.
  """

  alias Sequent.Answer
  alias Sequent.Index
  alias Sequent.Store

  @typedoc "What a check found out about each of some modules."
  @type found :: %{module() => list()}

  @doc """
  What is known about some modules. `question` says what was asked, with every option that can change an answer.

  `ask` gets the modules about which nothing is known, all at once, and answers for each of them. It is not called when there
  are none. `known` is called before that with what is known.
  """
  @spec run(Index.t(), Store.t() | nil, {term(), [module()]}, (found() -> term()), ([module()] ->
                                                                                      {:ok,
                                                                                       found()}
                                                                                      | error)) ::
          {:ok, found()} | error
        when error: {:error, term()}
  def run(index, store, {question, modules}, known, ask) do
    keys = Map.new(modules, &{&1, Index.key(index, &1, question)})

    kept =
      for {module, key} <- keys,
          {:ok, found} <- [Store.fetch_term(store, key)],
          into: %{},
          do: {module, found}

    known.(kept)

    with [_ | _] = missing <- Enum.reject(modules, &is_map_key(kept, &1)),
         {:ok, found} <- ask.(missing) do
      for {module, found} <- found, do: keep(store, keys[module], found)
      {:ok, Map.merge(kept, found)}
    else
      [] -> {:ok, kept}
      {:error, _} = error -> error
    end
  end

  @doc """
  The same for a question about everything at once. `question` has to hold all that the answers depend on.
  """
  @spec all(Store.t() | nil, term(), (-> {:ok, [Answer.t()]} | error)) ::
          {:ok, [Answer.t()]} | error
        when error: {:error, term()}
  def all(store, question, ask) do
    key = Store.key(:erlang.term_to_binary({:all, question}))

    with :error <- Store.fetch_term(store, key), {:ok, answers} <- ask.() do
      keep(store, key, answers)
      {:ok, answers}
    end
  end

  defp keep(store, key, found) do
    unless Enum.any?(found, &match?(%Answer{verdict: :aborted}, &1)),
      do: Store.put_term(store, key, found)
  end
end
