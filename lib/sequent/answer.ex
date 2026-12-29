defmodule Sequent.Answer do
  @moduledoc """
  Records the verdict, supporting evidence and unresolved assumptions for one claim.

  | Verdict | Meaning |
  |---------|---------|
  | `:proved` | Holds for every allowed input |
  | `:proved_if` | Holds if the listed assumptions hold |
  | `:proved_if_returns` | Holds whenever the call returns. It may also not return |
  | `:refuted` | Fails for a real input, which is given |
  | `:unknown` | No answer, with a kind of reason |
  | `:aborted` | The check did not finish, with a kind of reason |

  For something that was written, `about` has its text as source and the names of its variables. `time` is what a comparison took, in milliseconds. It is 0 for everything else.

  `stuck_at` has arguments for which the engine could not show an open claim, although the real code did not fail with them.

  `up_to` says that an open claim holds as long as no list has more elements than this, see `Sequent.Short`.

  `assumptions` are what the answer takes for granted. `leans_on` has the same kind of things, but these were shown as well: it is what
  the proof used of other functions.

  `trouble` is only there while an answer is looked for: what kept the engine from saying more, see `Sequent.Engine.Session.note/2`.

  An answer names every part of the program that the claim can reach and that was not understood.
  """

  alias Sequent.State

  @enforce_keys [:claim, :verdict]
  defstruct [
    :claim,
    :verdict,
    :kind,
    :detail,
    :file,
    :line,
    :about,
    :example,
    :stuck_at,
    :up_to,
    sites: [],
    unknowns: [],
    assumptions: [],
    leans_on: [],
    except: [],
    runs: nil,
    time: 0,
    trouble: nil
  ]

  @type verdict :: :proved | :proved_if | :proved_if_returns | :refuted | :unknown | :aborted

  @typedoc "Why there is no answer. `SQ.01` lists the meaning of each kind."
  @type kind ::
          :open
          | :budget
          | :never_returns
          | :callee_requires
          | :empty_requires
          | :wrong_example
          | :refuted_assumption
          | :not_checkable
          | :unsupported
          | :setup
          | :guard
          | :engine
          | :usage
          | :compile
          | :deps_changed
          | :internal

  @typedoc "What was asked, and about which function."
  @type claim :: {atom(), mfa()}

  @typedoc """
  Something that an answer rests on:

    * `{:returns, what, position}` - this call gives a value: it ends, and does not raise;
    * `{:spec, function}` - this function keeps its `@spec`;
    * `{:spec_for, function, types}` - this function keeps its `@spec` for these types, see `Sequent.Types.Generic`;
    * `{:ensures, function}` - this function keeps its `@ensures`;
    * `{:law, law}` - this law holds. It was named with `uses:`, and there is no proof of it;
    * `{:trusted, function}` - all that is claimed about this function holds, as its `@trusted` says;
    * `{:same, function}` - this function behaves as it did in the earlier version;
    * `{:walk, function, position}` - walking the value has no effects;
    * `{:model, function, model}` - this function behaves like its model, see `Sequent.Modelled`.
  """
  @type assumption ::
          {:returns, term(), State.position() | nil}
          | {:spec, mfa()}
          | {:spec_for, mfa(), Sequent.Types.Generic.instance()}
          | {:ensures, mfa()}
          | {:law, mfa()}
          | {:trusted, mfa()}
          | {:same, mfa()}
          | {:walk, term(), State.position()}
          | {:model, mfa(), mfa()}

  @typedoc """
  A real call that shows a failure: its arguments and what happened. When two versions are compared, `before` is what
  happened in the earlier one. For an `@ensures`, `judged` is what the condition gave for the result.
  """
  @type example :: %{
          required(:arguments) => [term()],
          required(:outcome) => Sequent.Runner.outcome(),
          optional(:before) => Sequent.Runner.outcome(),
          optional(:judged) => {:returned, term()} | {:raised, String.t()}
        }

  @typedoc """
  How many calls were made, how many of them returned, and how many were stopped because they took too many steps or too much
  memory.
  """
  @type runs :: %{
          tried: non_neg_integer(),
          returned: non_neg_integer(),
          stopped: non_neg_integer()
        }

  @type t :: %__MODULE__{
          claim: claim(),
          verdict: verdict(),
          kind: kind() | nil,
          detail: term(),
          file: String.t() | nil,
          line: non_neg_integer() | nil,
          about:
            %{optional(:tactic) => module(), text: String.t() | nil, names: [String.t()]} | nil,
          example: example() | nil,
          stuck_at: [term()] | nil,
          up_to: pos_integer() | nil,
          sites: [State.site()],
          unknowns: [State.unknown()],
          assumptions: [assumption()],
          leans_on: [assumption()],
          except: [module()],
          runs: runs() | nil,
          time: non_neg_integer(),
          trouble: Sequent.Engine.Session.trouble() | nil
        }

  @doc """
  Do two answers about the same claim say the same? An edit moves lines, and that alone is no news.

      iex> answer = %Sequent.Answer{claim: {:law, {Shop, :adds_up, 2}}, verdict: :proved, line: 4}
      iex> {Sequent.Answer.same?(answer, %{answer | line: 9}), Sequent.Answer.same?(answer, %{answer | verdict: :unknown})}
      {true, false}
  """
  @spec same?(t(), t()) :: boolean()
  def same?(a, b), do: news(a) == news(b)

  defp news(answer) do
    {answer.verdict, answer.kind, answer.example,
     MapSet.new(answer.assumptions, &without_position/1), MapSet.new(answer.unknowns, & &1.what),
     MapSet.new(answer.sites, & &1.reason)}
  end

  defp without_position({kind, what, _}) when kind in [:returns, :walk], do: {kind, what}
  defp without_position(assumption), do: assumption

  # From strongest to weakest.
  @order [:proved, :proved_if, :proved_if_returns, :unknown, :aborted, :refuted]

  @doc """
  The weakest of several verdicts. That is the verdict for all of them together.

      iex> Sequent.Answer.weakest([:proved, :proved_if_returns, :proved_if])
      :proved_if_returns
      iex> Sequent.Answer.weakest([:unknown, :refuted, :aborted])
      :refuted
  """
  @spec weakest([verdict()]) :: verdict()
  def weakest(verdicts), do: Enum.max_by(verdicts, &rank/1, fn -> :proved end)

  @doc """
  How weak a verdict is, starting with 0 for `:proved`.

      iex> Sequent.Answer.rank(:proved)
      0
  """
  @spec rank(verdict()) :: non_neg_integer()
  def rank(verdict), do: Enum.find_index(@order, &(&1 == verdict))
end
