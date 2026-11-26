defmodule Slink.Links.Changes.EnsureVisibilityChange do
  @moduledoc """
  Rejects `public -> private` while users other than the submitter have
  collected the link.

  Making a link private hides the whole row, so other people's collections
  would silently disappear. The check runs inside the action transaction with
  the same row lock used by collect, preventing a collection from slipping in
  between the count and the update.
  """

  use Ash.Resource.Change

  alias Slink.Links.LinkLocks

  @impl true
  def change(changeset, _opts, _context) do
    new_visibility = Ash.Changeset.get_attribute(changeset, :visibility)

    if new_visibility == :private and changeset.data.visibility != :private do
      Ash.Changeset.before_action(changeset, &ensure_no_other_collectors/1)
    else
      changeset
    end
  end

  defp ensure_no_other_collectors(changeset) do
    %{id: link_id, submitter_id: submitter_id} = changeset.data

    if LinkLocks.other_collectors?(link_id, submitter_id) do
      Ash.Changeset.add_error(
        changeset,
        Ash.Error.Changes.InvalidAttribute.exception(
          field: :visibility,
          value: :private,
          message: "cannot be private while other users have collected this link"
        )
      )
    else
      changeset
    end
  end
end
