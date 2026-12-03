defmodule Slink.Links.Changes.SetUserLinkTimestamp do
  @moduledoc """
  Sets a UserLink status timestamp when creating or transitioning its state.

  Transition actions take the shared link row lock and preserve an existing
  timestamp, so duplicate requests remain idempotent.
  """

  use Ash.Resource.Change

  alias Slink.Links.LinkLocks

  @impl true
  def change(changeset, opts, context) do
    attribute = Keyword.fetch!(opts, :attribute)

    case Keyword.fetch!(opts, :mode) do
      :create ->
        Ash.Changeset.before_action(changeset, fn changeset ->
          timestamp =
            Ash.Changeset.get_attribute(changeset, attribute) || DateTime.utc_now()

          Ash.Changeset.force_change_attribute(changeset, attribute, timestamp)
        end)

      :ensure ->
        Ash.Changeset.before_action(changeset, fn changeset ->
          set_timestamp_if_collectable(changeset, attribute, context.actor, :ensure)
        end)

      :refresh ->
        Ash.Changeset.before_action(changeset, fn changeset ->
          set_timestamp_if_collectable(changeset, attribute, context.actor, :refresh)
        end)

      :clear ->
        Ash.Changeset.force_change_attribute(changeset, attribute, nil)
    end
  end

  defp set_timestamp_if_collectable(changeset, attribute, actor, mode) do
    link_id = Ash.Changeset.get_data(changeset, :link_id)
    actor_id = actor && actor.id

    if LinkLocks.collectable?(link_id, actor_id) do
      case Slink.Links.UserLink.fetch(actor, link_id) do
        {:ok, user_link} when not is_nil(user_link) ->
          timestamp =
            case mode do
              :ensure -> Map.get(user_link, attribute) || DateTime.utc_now()
              :refresh -> DateTime.utc_now()
            end

          Ash.Changeset.force_change_attribute(changeset, attribute, timestamp)

        {:ok, nil} ->
          add_not_available_error(changeset)

        {:error, error} ->
          Ash.Changeset.add_error(changeset, error)
      end
    else
      add_not_available_error(changeset)
    end
  end

  defp add_not_available_error(changeset) do
    Ash.Changeset.add_error(
      changeset,
      Ash.Error.Changes.InvalidAttribute.exception(
        field: :link_id,
        message: "is not available"
      )
    )
  end
end
