defmodule Slink.Links.Changes.SetTagName do
  @moduledoc """
  Renames a tag, including a change of casing only.

  `tags.name` is a `citext` column, so `Ash.Type.equal?/3` treats `"ai"` and
  `"AI"` as the same value and `Ash.Changeset.change_attribute/3` silently
  drops the edit. That would prevent administrators from standardizing a tag
  entered in lowercase. The requested name arrives as an action argument and is
  written straight into the changeset's attribute changes so the new casing
  reaches the data layer.
  """

  use Ash.Resource.Change

  @impl true
  def change(changeset, _opts, _context) do
    case Ash.Changeset.fetch_argument(changeset, :name) do
      {:ok, name} ->
        changeset
        |> Ash.Changeset.force_change_attribute(:name, name)
        |> Ash.Changeset.before_action(fn changeset ->
          %{
            changeset
            | attributes: Map.put(changeset.attributes, :name, Ash.CiString.new(name))
          }
        end)

      :error ->
        changeset
    end
  end
end
