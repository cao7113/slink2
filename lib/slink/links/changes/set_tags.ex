defmodule Slink.Links.Changes.SetTags do
  @moduledoc """
  Replaces the link's public tags from the `tag_names` argument.

  Names are trimmed, blank names are ignored, duplicates are removed
  case-insensitively, and missing tags are created in the global tag namespace.
  The whole set is replaced: tags not in the list are unlinked from this link.
  """

  use Ash.Resource.Change

  alias Slink.Links.Tag

  @max_name_length 50

  @impl true
  def change(changeset, _opts, _context) do
    case Ash.Changeset.get_argument(changeset, :tag_names) do
      names when is_list(names) ->
        with {:ok, names} <- normalize_names(names),
             {:ok, tags} <- find_or_create_tags(names) do
          Ash.Changeset.manage_relationship(changeset, :tags, tags, type: :append_and_remove)
        else
          {:error, error} when is_binary(error) ->
            Ash.Changeset.add_error(
              changeset,
              Ash.Error.Changes.InvalidAttribute.exception(
                field: :tag_names,
                message: error
              )
            )

          {:error, error} ->
            Ash.Changeset.add_error(changeset, error)
        end

      nil ->
        changeset

      _other ->
        Ash.Changeset.add_error(
          changeset,
          Ash.Error.Changes.InvalidAttribute.exception(
            field: :tag_names,
            message: "must be a list of tag names"
          )
        )
    end
  end

  defp normalize_names(names) do
    if Enum.all?(names, &is_binary/1) do
      names =
        names
        |> Enum.map(&String.trim/1)
        |> Enum.reject(&(&1 == ""))
        |> Enum.uniq_by(&String.downcase/1)

      if Enum.any?(names, &(String.length(&1) > @max_name_length)) do
        {:error, "each tag must be #{@max_name_length} characters or fewer"}
      else
        {:ok, names}
      end
    else
      {:error, "must be a list of tag names"}
    end
  end

  defp find_or_create_tags(names) do
    Enum.reduce_while(names, {:ok, []}, fn name, {:ok, tags} ->
      case Tag.find_or_create(name) do
        {:ok, tag} -> {:cont, {:ok, [tag | tags]}}
        {:error, error} -> {:halt, {:error, error}}
      end
    end)
    |> case do
      {:ok, tags} -> {:ok, Enum.reverse(tags)}
      error -> error
    end
  end
end
