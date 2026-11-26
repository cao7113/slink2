defmodule Slink.Links.Changes.PrepareUrl do
  @moduledoc """
  Normalizes `url`, stores its canonical `url_key`, and derives the link's site.

  Runs before insert/update, so the URL uniqueness constraint and the site
  foreign key are always based on the normalized value rather than on the raw
  input.
  """

  use Ash.Resource.Change

  alias Slink.Links.Site
  alias Slink.Links.UrlNormalizer

  @impl true
  def change(changeset, _opts, _context) do
    if Ash.Changeset.changing_attribute?(changeset, :url) do
      url = Ash.Changeset.get_attribute(changeset, :url)

      case UrlNormalizer.normalize(url) do
        {:ok, normalized} ->
          put_normalized_url(changeset, normalized)

        {:error, reason} ->
          Ash.Changeset.add_error(
            changeset,
            Ash.Error.Changes.InvalidAttribute.exception(
              field: :url,
              value: url,
              message: message(reason)
            )
          )
      end
    else
      changeset
    end
  end

  defp put_normalized_url(changeset, normalized) do
    case get_or_create_site(normalized) do
      {:ok, site} ->
        changeset
        |> Ash.Changeset.force_change_attribute(:url, normalized.url)
        |> Ash.Changeset.force_change_attribute(:url_key, normalized.key)
        |> Ash.Changeset.force_change_attribute(:site_id, site.id)

      {:error, error} ->
        Ash.Changeset.add_error(changeset, error)
    end
  end

  defp get_or_create_site(%{host: host, origin: origin}) do
    Site
    |> Ash.Changeset.for_create(:upsert, %{
      host: host,
      name: host,
      url: origin
    })
    |> Ash.create(domain: Slink.Links, authorize?: false)
  end

  defp message(:empty), do: "is required"
  defp message(:whitespace), do: "must not contain whitespace"
  defp message(:unsupported_scheme), do: "must use http or https"
  defp message(:missing_host), do: "must include a host"
  defp message(:invalid_query), do: "contains an invalid query string"
  defp message(_reason), do: "is not a valid URL"
end
