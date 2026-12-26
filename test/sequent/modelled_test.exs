defmodule Sequent.ModelledTest do
  use ExUnit.Case, async: true

  alias Sequent.Index
  alias Sequent.Laws
  alias Sequent.Modelled
  alias Sequent.Program
  alias Sequent.Purity
  alias Sequent.Sweep
  alias Sequent.Test.Models.Model
  alias Sequent.Test.Models.Real
  alias Sequent.Test.Models.User

  @own [Model, Real, User]

  # The claims about a function of `User`, with the model for one function of `Real`.
  @pairs [
    {:twice, :amount, nil, [:unknown, :proved_if_returns]},
    {:twice, :amount, :amount, [:proved_if, :proved_if]},
    {:shared, :share, nil, [:unknown, :unknown]},
    {:shared, :share, :share, [:proved_if, :proved_if]},
    {:total, :share, nil, [:unknown, :unknown]},
    {:total, :share, :share, [:proved_if, :proved_if]},
    # `both/1` returns if `send/2` does.
    {:both, :tell, nil, [:proved_if, :unknown]},
    {:both, :tell, :tell, [:proved_if, :proved_if]},
    # This one hands everything to the real function, so there is no more to know than before.
    {:both, :tell, :tell_as_it_is, [:proved_if, :unknown]},
    # A model for something that is not called changes nothing.
    {:without, :tell, :tell, [:proved, :proved]}
  ]

  test "a proof reads the model, and says that it leans on it" do
    for {name, function, model, expected} <- @pairs do
      program = program(if(model, do: [{function, model}], else: []))

      {:ok, answers} = Sweep.run(program, [{:new, User, name, 1}], runs: 20)
      assert {name, model, Enum.map(answers, & &1.verdict)} == {name, model, expected}

      for %{verdict: :proved_if} = answer <- answers, model != nil do
        assert {:model, {Real, function, 1}, {Model, model, 1}} in answer.assumptions
        assert model == :tell_as_it_is or length(answer.assumptions) == 1
      end
    end
  end

  test "a law and an @ensures about a function with a model" do
    for {pairs, expected} <- [
          {[], [amounts_add_up: :unknown, more: :unknown]},
          {[amount: :amount], [amounts_add_up: :proved_if, more: :proved_if]}
        ] do
      program = program(pairs)
      {:ok, %{answers: answers}} = Laws.run(program, Laws.goals(program, [User]), runs: 20)

      assert for(%{claim: {_, {_, name, _}}} = answer <- answers, do: {name, answer.verdict}) ==
               expected

      for %{verdict: :proved_if} = answer <- answers,
          do: assert({:model, {Real, :amount, 1}, {Model, :amount, 1}} in answer.assumptions)
    end
  end

  test "both are run on the same arguments, and one difference is enough" do
    found = compare(amount: :amount, share: :share)
    assert [{:agree, 400}, {:agree, 400}] = found

    assert [
             {:differ,
              %{arguments: [[0, 0, 0, 0]], outcome: {:returned, 4}, before: {:returned, 3}}}
           ] =
             compare(amount: :wrong_from_four)

    assert [{:differ, %{arguments: [0], outcome: {:raised, :error, _}, before: {:returned, 0}}}] =
             compare(share: :wrong_for_zero)
  end

  test "a function with an effect is never run, whatever its model says" do
    Process.register(self(), :sequent_models_test)
    program = program(tell: :tell)

    # The message comes when it is run.
    Real.tell(7)
    assert_received {:told, 7}

    assert compare(tell: :tell) == [{:not_run, {:erlang, :unique_integer, 0}}]
    {:ok, _} = Sweep.run(program, [{:new, User, :both, 1}], runs: 20)
    refute_received {:told, _}

    assert Purity.taken_as_pure?(program, {:new, User, :both, 1})
    refute Purity.pure?(program, {:new, User, :both, 1})
    refute Purity.taken_as_pure?(program(tell: :tell_as_it_is), {:new, User, :both, 1})
  end

  test "a name that does not exist is found" do
    entry = %{function: {Real, :amount, 1}, model: {Model, :amount, 1}, line: 1}
    gone = %{entry | model: {Model, :amuont, 1}}

    assert Modelled.missing(program([]), [entry]) == nil
    assert Modelled.missing(program([]), [entry, gone]) == {gone, {Model, :amuont, 1}}
    assert Modelled.missing(program([]), [%{entry | function: {:erlang, :phash2, 1}}]) == nil
  end

  test "nothing is kept when a model is named, changed or taken away" do
    beams = for module <- @own, do: module |> :code.get_object_code() |> elem(1)
    models = %{{Real, :amount, 1} => {Model, :amount, 1}}

    [none, right, wrong] =
      for models <- [%{}, models, %{{Real, :amount, 1} => {Model, :wrong_from_four, 1}}],
          do: Index.new(beams, [], nil, models)

    assert Index.reach(none, [User]) == [Real, User]
    assert Index.reach(right, [User]) == @own
    keys = for index <- [none, right, wrong], do: Index.key(index, :question)
    assert keys == Enum.uniq(keys)
  end

  defp compare(pairs) do
    {:ok, found} = Modelled.compare(program(pairs), entries(pairs), [])
    found
  end

  defp program(pairs), do: Program.new(models: Modelled.by_function(entries(pairs)), own: @own)

  defp entries(pairs) do
    for {function, model} <- pairs,
        do: %{function: {Real, function, 1}, model: {Model, model, 1}, line: 1}
  end
end
