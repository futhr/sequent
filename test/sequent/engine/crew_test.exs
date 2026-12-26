defmodule Sequent.Engine.CrewTest do
  use ExUnit.Case, async: true

  alias Sequent.Engine
  alias Sequent.Engine.Crew
  alias Sequent.Engine.Session

  @closed "(set-logic ALL)\n(assert false)\n(check-sat)\n"
  @open "(set-logic ALL)\n(check-sat)\n"
  # A cube is never the sum of two cubes. No solver finds that out by itself.
  @hard """
  (set-logic ALL)
  (declare-const x Int)(declare-const y Int)(declare-const z Int)
  (assert (and (> x 2) (> y 2) (> z 2) (= (+ (* x x x) (* y y y)) (* z z z))))
  (check-sat)
  """

  defp session(crew) do
    {:ok, session} = Session.new(steps: 20_000)
    %{session | crew: crew}
  end

  defp who(item, session) do
    Process.sleep(3)
    {{item, self()}, session}
  end

  test "helpers take a share, and the results keep their order" do
    assert {:ok, results, _} = Crew.each(session(Crew.new(1, 4)), Enum.to_list(1..40), &who/2)
    {items, workers} = Enum.unzip(results)
    assert items == Enum.to_list(1..40)
    assert length(Enum.uniq(workers)) in 2..4
  end

  test "nobody helps while everybody is busy" do
    crew = Crew.new(4, 4)
    assert Crew.each(session(crew), Enum.to_list(1..40), &who/2) == :alone
    for _ <- 1..3, do: Crew.done(crew)
    assert {:ok, _, _} = Crew.each(session(crew), Enum.to_list(1..40), &who/2)
    assert Crew.each(session(crew), [1, 2], &who/2) == :alone
    assert Crew.each(session(nil), Enum.to_list(1..40), &who/2) == :alone
  end

  # Each question has a number in it, so none of them is known from before.
  defp questions(texts),
    do: for({text, at} <- Enum.with_index(texts), do: "; #{at}\n" <> text)

  defp ask(session, questions) do
    Enum.map_reduce(questions, session, fn question, session ->
      {outcome, session} = Engine.prove(session, question, certificate: :later, retry: false)
      {{outcome, session.asked, session.exhausted}, session}
    end)
  end

  test "answers that were found ahead are used as if they had been asked for just then" do
    for texts <- [
          List.duplicate(@closed, 6) ++ List.duplicate(@open, 6),
          Enum.intersperse(List.duplicate(@hard, 8), @closed)
        ] do
      questions = questions(texts)
      {alone, session} = ask(session(nil), questions)
      Session.stop(session)

      {found, session} = Engine.ahead(session(Crew.new(1, 4)), questions, &{:found, [&1]})
      assert found == List.duplicate(:found, length(questions))
      assert session.asked == 0 and session.exhausted == 0
      assert {^alone, session} = ask(session, questions)
      Session.stop(session)
    end
  end
end
