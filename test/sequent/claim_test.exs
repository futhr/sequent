defmodule Sequent.ClaimTest do
  use ExUnit.Case, async: true

  alias Sequent.Claim
  alias Sequent.Engine.Certificate
  alias Sequent.Engine.Session
  alias Sequent.Laws
  alias Sequent.Program
  alias Sequent.State
  alias Sequent.Test.FakeEngine
  alias Sequent.Test.Versions

  # A number that is above 0, and places that may fail for some conditions about it.
  setup do
    {a, state} = State.fresh(State.new(Program.new()), :Int)
    state = State.fact(state, {:>=, [a, 1]})
    never = {:<, [a, 0]}
    sometimes = {:=, [a, 7]}
    %{state: state, a: a, never: never, sometimes: sometimes}
  end

  defp with_sites(state, places) do
    sites =
      for {{reason, condition}, line} <- Enum.with_index(places, 1),
          do: %{reason: reason, when: condition, at: %{side: :new, module: A, line: line}}

    %{state | sites: sites, raised: Sequent.Term.any(for {_, condition} <- places, do: condition)}
  end

  # The answer, and how many certificates were asked for while it was looked for.
  defp returns(session, state) do
    test = self()

    counter =
      spawn_link(fn ->
        count = fn count, number ->
          receive do
            {:trace, _, :call, _} -> count.(count, number + 1)
            :done -> send(test, {:certificates, number})
          end
        end

        count.(count, 0)
      end)

    {:module, _} = Code.ensure_loaded(Certificate)
    trace = :trace.session_create(:certificates, counter, [])
    1 = :trace.function(trace, {Certificate, :check, 2}, true, [:global])
    :trace.process(trace, self(), true, [:call])
    {answer, session} = Claim.returns(session, state, {:never_raises, {A, :f, 1}})
    :trace.session_destroy(trace)
    send(counter, :done)
    Session.stop(session)
    assert_receive {:certificates, number}
    {answer, number}
  end

  defp lines(answer), do: for(site <- answer.sites, do: site.at.line)

  @tag :tmp_dir
  test "a claim about known values needs no question", %{tmp_dir: folder} do
    log = Path.join(folder, "asked")

    engine =
      FakeEngine.script("""
      while read -r line; do
        case "$line" in *check-sat*) echo asked >> "#{log}"; echo unknown ;; esac
        case "$line" in *echo*) tag=${line#*\\"}; echo "\\"${tag%\\"*}\\"" ;; esac
      done
      """)

    program =
      Versions.single("""
      defmodule Known do
        use Sequent
        law sum(), do: 1 + 1 == 2
        law text(), do: String.length("abc") == 3 and String.upcase("a") == "A"
        law list(), do: Enum.sum([1, 2]) == 3 and [1, 2] ++ [3] == [1, 2, 3]
        law pattern(), do: match?({:ok, [_ | _]}, {:ok, [1]})
        law unknown(n :: integer()), do: n * n >= n
      end
      """)

    verdicts = fn laws ->
      goals =
        for [%{claim: {_, {_, name, _}}} | _] = goals <- Laws.goals(program, [Known]),
            name in laws,
            do: goals

      {:ok, %{answers: answers}} = Laws.run(program, goals, runs: 0, path: engine, jobs: 1)
      for %{claim: {_, {_, name, _}}} = answer <- answers, into: %{}, do: {name, answer.verdict}
    end

    assert verdicts.([:sum, :text, :list, :pattern]) ==
             Map.from_keys([:sum, :text, :list, :pattern], :proved)

    refute File.exists?(log)
    # The engine that knows nothing is asked for the other one.
    refute verdicts.([:unknown]) == %{unknown: :proved}
    assert File.exists?(log)
  end

  test "places are left out without a certificate as long as nothing is proved", context do
    {:ok, session} = Session.new()

    state =
      with_sites(context.state, [
        {:badarg, context.never},
        {:badarith, context.sometimes},
        {:function_clause, context.never}
      ])

    assert {%{verdict: :unknown, kind: :open} = answer, 0} = returns(session, state)
    assert lines(answer) == [2]
  end

  test "a claim that is proved has a certificate for each place that was left out", context do
    {:ok, session} = Session.new()

    state =
      with_sites(context.state, [
        {:badarg, context.never},
        {{:unknown_call, {:f, 1}}, context.sometimes},
        {:function_clause, {:=, [context.a, 0]}}
      ])

    assert {%{verdict: :proved_if, assumptions: [{:returns, {:f, 1}, _}]} = answer, 2} =
             returns(session, state)

    assert lines(answer) == [2]
  end

  test "an engine that lies about a place proves nothing", context do
    # It says that nothing fails, except when it is asked about all places at once.
    engine =
      FakeEngine.script("""
      answer=unsat
      while read -r line; do
        case "$line" in
          *"(or (= x0 7)"*) answer=sat ;;
        esac
        case "$line" in
          *check-sat*) echo "$answer"; answer=unsat ;;
        esac
        case "$line" in
          *echo*) tag=${line#*\\"}; echo "\\"${tag%\\"*}\\"" ;;
        esac
      done
      """)

    {:ok, session} = Session.new(path: engine)

    state =
      with_sites(context.state, [
        {:badarg, context.sometimes},
        {:function_clause, context.never}
      ])

    assert {%{verdict: :unknown, kind: :open} = answer, 2} = returns(session, state)
    assert lines(answer) == [1]
  end
end
