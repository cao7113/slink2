defmodule Slink.Links.Changes.SetLastEditor do
  @moduledoc """
  Records the authenticated actor as the link's last editor.
  """

  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, %{actor: %{id: actor_id}}) when is_binary(actor_id) do
    Ash.Changeset.force_change_attribute(changeset, :last_editor_id, actor_id)
  end

  def change(changeset, _opts, _context), do: changeset
end
