defmodule Slink.Links.Changes.EnsureDeletable do
  @moduledoc """
  Applies the hard-delete rules.

  Administrators may delete any link. The submitter may delete it only when no
  one else has collected it. The reference count is taken under the link's row
  lock so a concurrent collect is either seen or blocked until the delete
  finishes.
  """

  use Ash.Resource.Change

  alias Slink.Links.LinkLocks

  @impl true
  def change(changeset, _opts, %{actor: actor}) do
    Ash.Changeset.before_action(changeset, fn changeset ->
      cond do
        is_nil(actor) ->
          add_forbidden_error(changeset)

        Slink.Admins.admin?(actor) ->
          changeset

        actor.id == changeset.data.submitter_id ->
          ensure_no_other_collectors(changeset)

        true ->
          add_forbidden_error(changeset)
      end
    end)
  end

  defp ensure_no_other_collectors(changeset) do
    %{id: link_id, submitter_id: submitter_id} = changeset.data

    if LinkLocks.other_collectors?(link_id, submitter_id) do
      Ash.Changeset.add_error(
        changeset,
        Ash.Error.Changes.InvalidAttribute.exception(
          field: :base,
          message: "cannot be deleted while other users have collected this link"
        )
      )
    else
      changeset
    end
  end

  defp add_forbidden_error(changeset) do
    Ash.Changeset.add_error(
      changeset,
      Ash.Error.Forbidden.exception([])
    )
  end
end
