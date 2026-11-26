defmodule Slink.Links.Changes.EnsureCollectible do
  @moduledoc """
  Only public links may be collected.

  Private links are invisible to everyone except the submitter, so a collect
  request against one must not reveal whether the row exists. Missing links and
  private links therefore fail with the same "not available" error.

  The link row is locked before the check, serializing collect against a
  concurrent visibility change.
  """

  use Ash.Resource.Change

  alias Slink.Links.LinkLocks

  @impl true
  def change(changeset, _opts, _context) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      link_id = Ash.Changeset.get_attribute(changeset, :link_id)

      if is_binary(link_id) and LinkLocks.locked_visibility(link_id) == "public" do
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
