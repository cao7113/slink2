defmodule Slink.Links.Changes.SetUserLinkOwner do
  @moduledoc """
  Sets `user_id` on a personal collection from the authenticated actor.
  """

  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, %{actor: %{id: actor_id}}) when is_binary(actor_id) do
    Ash.Changeset.force_change_attribute(changeset, :user_id, actor_id)
  end

  def change(changeset, _opts, _context), do: changeset
end
