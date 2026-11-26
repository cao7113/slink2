defmodule Slink.Accounts.Changes.GrantSubmitAccess do
  @moduledoc """
  Grants link submission access by stamping the current time.

  The first grant time is preserved: granting an already-eligible user is a
  no-op, so `allow_submit_at` keeps recording when access was originally
  opened. Administrators trigger this without supplying a timestamp.
  """

  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, _context) do
    if is_nil(changeset.data.allow_submit_at) do
      Ash.Changeset.force_change_attribute(changeset, :allow_submit_at, DateTime.utc_now())
    else
      changeset
    end
  end
end
