defmodule Slink.Links.Changes.SetSubmitter do
  @moduledoc """
  Sets `submitter_id` from the authenticated actor.

  `submitter_id` is never accepted from input, so a client cannot claim a link
  on someone else's behalf.
  """

  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, %{actor: %{id: actor_id}}) when is_binary(actor_id) do
    Ash.Changeset.force_change_attribute(changeset, :submitter_id, actor_id)
  end

  def change(changeset, _opts, _context), do: changeset
end
