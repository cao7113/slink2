defmodule Slink.Links.Changes.PrepareUrl do
  @moduledoc """
  Normalizes `url`, stores its `url_key`, and derives the link's site.

  Runs before insert/update, so the URL uniqueness constraint and the site
  foreign key are always based on the normalized value rather than on the raw
  input.

  Callers that already parsed the URL (for example `Links.submit_link/3`) pass
  the `Slink.Links.Url` through the action's private `:parsed_url` argument; in
  that case it is reused as-is. Every other writer - AshAdmin, the JSON API,
  scripts that build changesets directly - still provides a string, which is
  parsed here. The argument is only trusted while it describes the same input
  as the `:url` attribute.
  """

  use Ash.Resource.Change

  alias Slink.Links.Site
  alias Slink.Links.Url

  @impl true
  def change(changeset, _opts, _context) do
    if Ash.Changeset.changing_attribute?(changeset, :url) do
      case parsed_url(changeset) do
        {:ok, parsed} ->
          put_normalized_url(changeset, parsed)

        {:error, error} ->
          Ash.Changeset.add_error(changeset, error)
      end
    else
      changeset
    end
  end

  defp parsed_url(changeset) do
    url = Ash.Changeset.get_attribute(changeset, :url)

    case Ash.Changeset.get_argument(changeset, :parsed_url) do
      %Url{raw: ^url} = parsed -> {:ok, parsed}
      _other -> Url.parse_for_changeset(url)
    end
  end

  defp put_normalized_url(changeset, %Url{} = parsed) do
    case get_or_create_site(parsed) do
      {:ok, site} ->
        changeset
        |> Ash.Changeset.force_change_attribute(:url, parsed.raw)
        |> Ash.Changeset.force_change_attribute(:url_key, parsed.key)
        |> Ash.Changeset.force_change_attribute(:site_id, site.id)

      {:error, error} ->
        Ash.Changeset.add_error(changeset, error)
    end
  end

  defp get_or_create_site(%Url{host: host, origin: origin}) do
    Site
    |> Ash.Changeset.for_create(:upsert, %{
      host: host,
      name: host,
      url: origin
    })
    |> Ash.create(domain: Slink.Links, authorize?: false)
  end
end
