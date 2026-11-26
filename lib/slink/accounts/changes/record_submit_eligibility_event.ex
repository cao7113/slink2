defmodule Slink.Accounts.Changes.RecordSubmitEligibilityEvent do
  @moduledoc """
  Records a submission-eligibility audit event in the same transaction as the
  change.

  A failed audit write fails the change: eligibility controls who may create
  links, so the history of grants and revocations must never be lost silently.
  `method` is derived from the actor — changes performed by an administrator
  are `:admin`, changes without an actor are `:ops`.
  """

  use Ash.Resource.Change

  alias Slink.Audit.Event

  @impl true
  def change(changeset, _opts, %{actor: actor}) do
    method = if actor, do: :admin, else: :ops

    Ash.Changeset.after_action(changeset, fn changeset, user ->
      previous = Ash.Changeset.get_data(changeset, :allow_submit_at)

      if previous == user.allow_submit_at do
        # Idempotent re-grant or re-revoke: record nothing.
        {:ok, user}
      else
        record_event(user, previous, method, actor)
      end
    end)
  end

  defp record_event(user, previous, method, actor) do
    granted? = not is_nil(user.allow_submit_at)

    attrs = %{
      event_type: event_type(granted?),
      actor_id: actor && actor.id,
      subject_type: "user",
      subject_id: user.id,
      details: %{
        allow_submit_at: user.allow_submit_at,
        previous_allow_submit_at: previous,
        method: method
      }
    }

    case Event
         |> Ash.Changeset.for_create(:record, attrs)
         |> Ash.create(domain: Slink.Audit, authorize?: false) do
      {:ok, _event} -> {:ok, user}
      {:error, error} -> {:error, error}
    end
  end

  defp event_type(true), do: "user.submit_eligibility_granted"
  defp event_type(false), do: "user.submit_eligibility_revoked"
end
