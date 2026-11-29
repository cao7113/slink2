defmodule Slink.Links.Changes.DeriveTitle do
  @moduledoc """
  Fills in a blank `title` from the link's URL.

  Runs after `PrepareUrl`, so the normalized URL is available. A title supplied
  by the user is left untouched.
  """

  use Ash.Resource.Change

  alias Slink.Links.UrlTitle

  @impl true
  def change(changeset, _opts, _context) do
    if blank?(Ash.Changeset.get_attribute(changeset, :title)) do
      url = Ash.Changeset.get_attribute(changeset, :url)
      Ash.Changeset.force_change_attribute(changeset, :title, UrlTitle.derive(url))
    else
      changeset
    end
  end

  defp blank?(nil), do: true
  defp blank?(title) when is_binary(title), do: String.trim(title) == ""
  defp blank?(_title), do: false
end
