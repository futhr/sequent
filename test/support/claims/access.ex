defmodule Sequent.Test.Claims.Access do
  @moduledoc """
  Who may do what: roles, sign-off by several people, a document that goes through states.

  Each `true_` law has a `false_` twin, which is the same claim with a mistake that people make.
  """

  use Sequent, check: :contracts

  @type role :: :guest | :member | :editor | :owner
  @type action :: :read | :comment | :edit | :delete | :invite

  @spec allowed?(role(), action()) :: boolean()
  def allowed?(:owner, _), do: true
  def allowed?(:editor, action), do: action in [:read, :comment, :edit]
  def allowed?(:member, action), do: action in [:read, :comment]
  def allowed?(:guest, action), do: action == :read

  @spec rank(role()) :: 0..3
  def rank(:guest), do: 0
  def rank(:member), do: 1
  def rank(:editor), do: 2
  def rank(:owner), do: 3

  law true_a_higher_role_can_do_more(low :: role(), high :: role(), action :: action()),
    requires: rank(low) <= rank(high) do
    implies(allowed?(low, action), allowed?(high, action))
  end

  law false_a_higher_role_can_do_more(low :: role(), high :: role(), action :: action()) do
    implies(allowed?(low, action), allowed?(high, action))
  end

  law true_only_owners_delete(role :: role()),
    do: implies(allowed?(role, :delete), role == :owner)

  law false_only_owners_edit(role :: role()), do: implies(allowed?(role, :edit), role == :owner)

  @type user :: %{id: integer(), role: role(), blocked: boolean()}

  @spec may?(user() | nil, action(), %{owner_id: integer()}) :: boolean()
  def may?(nil, _, _), do: false
  def may?(%{blocked: true}, _, _), do: false
  def may?(%{id: id}, _, %{owner_id: id}), do: true
  def may?(%{role: role}, action, _), do: allowed?(role, action)

  law true_blocked_users_can_do_nothing(
        user :: user(),
        action :: action(),
        page :: %{owner_id: integer()}
      ) do
    implies(user.blocked, not may?(user, action, page))
  end

  law false_owners_can_do_everything(
        user :: user(),
        action :: action(),
        page :: %{owner_id: integer()}
      ) do
    implies(user.id == page.owner_id, may?(user, action, page))
  end

  law true_nobody_can_do_nothing(action :: action(), page :: %{owner_id: integer()}) do
    may?(nil, action, page) == false
  end

  law false_owner_can_do_everything(
        user :: user(),
        action :: action(),
        page :: %{owner_id: integer()}
      ) do
    implies(user.role == :owner, may?(user, action, page))
  end

  # -- Sign-off ----------------------------------------------------------------------------------

  @type vote :: %{by: integer(), says: :yes | :no}

  @spec approvals([vote()], integer()) :: non_neg_integer()
  def approvals([], _), do: 0

  def approvals([%{by: by, says: :yes} | rest], author) when by != author,
    do: 1 + approvals(rest, author)

  def approvals([_ | rest], author), do: approvals(rest, author)

  @spec approved?([vote()], integer()) :: boolean()
  def approved?(votes, author), do: approvals(votes, author) >= 2

  law true_own_votes_do_not_count(votes :: [vote()], author :: integer(), says :: :yes | :no) do
    approvals([%{by: author, says: says} | votes], author) == approvals(votes, author)
  end

  law false_votes_do_not_count(votes :: [vote()], author :: integer(), by :: integer()) do
    approvals([%{by: by, says: :yes} | votes], author) == approvals(votes, author)
  end

  law true_no_more_approvals_than_votes(votes :: [vote()], author :: integer()) do
    approvals(votes, author) <= length(votes)
  end

  law false_fewer_approvals_than_votes(votes :: [vote()], author :: integer()) do
    approvals(votes, author) < length(votes)
  end

  law true_a_further_vote_never_takes_approval_away(
        votes :: [vote()],
        more :: [vote()],
        author :: integer()
      ) do
    implies(approved?(votes, author), approved?(votes ++ more, author))
  end

  law false_a_further_vote_changes_nothing(
        votes :: [vote()],
        more :: [vote()],
        author :: integer()
      ) do
    approved?(votes ++ more, author) == approved?(votes, author)
  end

  # -- States ------------------------------------------------------------------------------------

  @type state :: :draft | :review | :published | :archived
  @type event :: :submit | :reject | :publish | :archive

  @spec next(state(), event()) :: state()
  def next(:draft, :submit), do: :review
  def next(:review, :reject), do: :draft
  def next(:review, :publish), do: :published
  def next(:published, :archive), do: :archived
  def next(state, _), do: state

  @spec run(state(), [event()]) :: state()
  def run(state, []), do: state
  def run(state, [event | rest]), do: state |> next(event) |> run(rest)

  law true_archived_is_final(events :: [event()]), do: run(:archived, events) == :archived
  law false_published_is_final(events :: [event()]), do: run(:published, events) == :published

  law true_published_stays_public(events :: [event()]) do
    run(:published, events) in [:published, :archived]
  end

  law false_draft_stays_private(events :: [event()]) do
    run(:draft, events) in [:draft, :review]
  end

  law true_a_draft_is_reviewed_first(event :: event()), do: next(:draft, event) != :published
  law false_a_review_is_not_published(event :: event()), do: next(:review, event) != :published

  law true_events_in_two_parts(state :: state(), a :: [event()], b :: [event()]) do
    run(state, a ++ b) == run(run(state, a), b)
  end

  law false_events_in_any_order(state :: state(), a :: [event()], b :: [event()]) do
    run(state, a ++ b) == run(state, b ++ a)
  end
end
