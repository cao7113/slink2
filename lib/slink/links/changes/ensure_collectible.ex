defmodule Slink.Links.Changes.EnsureCollectible do
  @moduledoc """
  Only public links, or the submitter's own private link, may receive personal
  UserLink state.

  Private links are invisible to everyone except the submitter, so a collect
  request from anyone else must not reveal whether the row exists. Missing
  links and other users' private links therefore fail with the same "not
  available" error.

  The link row is locked before the check, serializing collect against a
  concurrent visibility change.
  """

  use Ash.Resource.Change

  alias Slink.Links.LinkLocks

  @impl true
  def change(changeset, _opts, context) do
    actor_id = context.actor && context.actor.id

    Ash.Changeset.before_action(changeset, fn changeset ->
      link_id = Ash.Changeset.get_attribute(changeset, :link_id)

      if is_binary(link_id) and LinkLocks.collectable?(link_id, actor_id) do
        changeset
      else
        Ash.Changeset.add_error(
          changeset,
          Ash.Error.Changes.InvalidAttribute.exception(
            field: :link_id,
            message: "is not available"
          )
        )
      end
    end)
  end
end
