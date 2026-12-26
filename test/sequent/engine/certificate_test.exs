defmodule Sequent.Engine.CertificateTest do
  use ExUnit.Case, async: true

  alias Sequent.Engine
  alias Sequent.Engine.Certificate
  alias Sequent.Engine.Session
  alias Sequent.Test.FakeEngine

  doctest Certificate

  @closed """
  (set-logic ALL)
  (declare-datatypes ((V 0)) (((I (i Int)) (N))))
  (declare-fun f (V) Bool)
  (declare-const x V)
  (define-fun small ((v V)) Bool (< (i v) 3))
  (assert (forall ((v V)) (=> (small v) (f v))))
  (assert (= x (I 2)))
  (assert (not (f x)))
  (check-sat)
  """

  test "a closed question gets an accepted proof" do
    assert Certificate.check(@closed) == :accepted
  end

  test "a question with a model gets none" do
    open = String.replace(@closed, "(assert (not (f x)))", "(assert (f x))")
    assert {:no_proof, _} = Certificate.check(open)
  end

  test "hints for the engine are kept away from the checker" do
    rule = "(=> (small v) (f v))"
    hinted = String.replace(@closed, rule, "(! #{rule} :pattern ((f v)))")
    assert {:rejected, _} = Certificate.check(hinted)
    assert Certificate.check(hinted, reference: @closed) == :accepted
  end

  test "the proof of another problem is rejected" do
    for {from, to} <- [
          {"(assert (not (f x)))", "(assert (f x))"},
          {"(= x (I 2))", "(= x (I 4))"},
          {"(< (i v) 3)", "(< (i v) 2)"},
          {"(=> (small v) (f v))", "(=> (small v) (f x))"},
          {"(assert (= x (I 2)))", ""}
        ] do
      other = String.replace(@closed, from, to)
      assert other != @closed
      assert {:rejected, _} = Certificate.check(@closed, reference: other)
    end
  end

  test "a proof that brings its own rule is rejected before the checker sees it" do
    for line <- [
          ~s[(include "mine.eo")],
          "(declare-rule trust () :args () :conclusion false)",
          "(declare-const @p1 Bool)",
          "(assume @p1 false) (include \"mine.eo\")",
          "(step @p1 false :rule trust",
          "; (step",
          "false"
        ] do
      assert {:rejected, _} = Certificate.scan(line)
    end

    assert {:rejected, "the proof is empty"} = Certificate.scan("")
  end

  test "a lying engine never leads to a proof" do
    open = String.replace(@closed, "(assert (not (f x)))", "(assert (f x))")
    liar = FakeEngine.script("printf 'unsat\\n(\\n(step @p1 false :rule trust)\\n)\\n'")
    assert {:rejected, _} = Certificate.check(open, cvc5: liar)

    {:ok, session} = Session.new(path: FakeEngine.answering("unsat"))
    assert {:open, session} = Engine.prove(session, open)
    assert {{:rejected, _}, session} = Engine.prove(session, open, cvc5: liar)
    Session.stop(session)
  end

  test "an engine that has no proof for one of its steps gives no proof" do
    honest =
      FakeEngine.script(
        "printf 'unsat\\n(\\n; WARNING: add trust step for SOMETHING\\n(step @p1 false :rule trust)\\n)\\n'"
      )

    assert {:no_proof, "; WARNING: add trust step for SOMETHING"} =
             Certificate.check(@closed, cvc5: honest)
  end

  test "only the exact word of the checker counts" do
    for body <- ["echo incomplete", "echo correct; exit 1", "echo 'not correct'", "exit 0"] do
      assert {:rejected, _} = Certificate.check(@closed, ethos: FakeEngine.script(body))
    end
  end

  test "a checker or prover that hangs is a failure" do
    slow = FakeEngine.hanging()
    assert Certificate.check(@closed, ethos: slow, guard: 300) == {:failed, :timeout}
  end
end
