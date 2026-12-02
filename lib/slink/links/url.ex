defmodule Slink.Links.Url do
  @moduledoc """
  A parsed URL: the value object every URL-based entry point builds a link from.

  This module only orchestrates URL identity: normalization lives in
  `Slink.Links.Url.Normalizer`. Title suggestion (`Slink.Links.Url.Title`) is a
  separate display concern and is intentionally not reachable from here.

  ## Fields

    * `raw` - the input with surrounding whitespace trimmed. This is the form
      stored in `links.url` and shown in the UI: it keeps the user's case,
      query, fragment and trailing slash. It is **not** used for comparison.
    * `key` - the normalized identity, persisted as `links.url_key` and backing
      the global uniqueness constraint. Different spellings of the same resource
      share one `key`.
    * `scheme`, `host`, `origin` - derived site information used to upsert the
      `Slink.Links.Site`.

  In short: `raw` is what people see, `key` is how the system decides "this is
  the same link". Normalization rules are documented in
  `docs/links-model.md` section 3.6.

  ## Why not an Ash type?

  `key` is derived, never user input: `Link.submit` does not accept it and
  `PrepareUrl` writes it. A custom Ash type would add ceremony without
  protecting any input path. Revisit that if `url_key` ever becomes an accepted
  input (CLI lookups, a `?url=` read endpoint).
  """

  alias Slink.Links.Url.Normalizer

  @enforce_keys [:raw, :key]
  defstruct [:raw, :key, :scheme, :host, :origin]

  @typedoc """
  Either a raw URL, or an already parsed one.

  Use it for entry points that accept URLs from several callers (domain
  functions, CLI, imports): parsing is idempotent, so passing a `%Url{}` through
  costs nothing and callers do not have to branch on the input shape.
  """
  @type url_ref :: t() | String.t()

  @type t :: %__MODULE__{
          raw: String.t(),
          key: String.t(),
          scheme: String.t() | nil,
          host: String.t() | nil,
          origin: String.t() | nil
        }

  @doc """
  Parses and normalizes `raw`.

  Accepts a `Slink.Links.Url.url_ref/0`: a `%Url{}` is returned as-is, so callers
  may pass an already parsed URL without checking the input shape.

  Returns `{:ok, t}` with every field populated, or `{:error, reason}` where
  `reason` is one of `:empty`, `:whitespace`, `:unsupported_scheme`,
  `:missing_host`, `:invalid_query` or `:invalid`.
  """
  @spec parse(url_ref()) :: {:ok, t()} | {:error, atom()}
  def parse(%__MODULE__{} = url), do: {:ok, url}

  def parse(raw) when is_binary(raw) do
    raw = String.trim(raw)

    with {:ok, parts} <- Normalizer.normalize(raw) do
      {:ok,
       %__MODULE__{
         raw: raw,
         key: parts.key,
         scheme: parts.scheme,
         host: parts.host,
         origin: parts.origin
       }}
    end
  end

  def parse(_raw), do: {:error, :invalid}

  @doc """
  Parses `raw` like `parse/1`, but turns a failure into an
  `Ash.Error.Changes.InvalidAttribute` on the `:url` field, ready to be returned
  from an action or added to a changeset.
  """
  @spec parse_for_changeset(url_ref()) :: {:ok, t()} | {:error, Exception.t()}
  def parse_for_changeset(raw) do
    case parse(raw) do
      {:ok, url} ->
        {:ok, url}

      {:error, reason} ->
        {:error,
         Ash.Error.Changes.InvalidAttribute.exception(
           field: :url,
           value: raw,
           message: Normalizer.error_message(reason)
         )}
    end
  end

  @doc """
  Builds the shared link attributes for creating a link from this URL.

  `raw` is the stored URL and extra keys are dropped, so callers cannot smuggle
  attributes the `:submit` action does not accept. `key` is derived again by the
  `Link` resource action (`PrepareUrl`), which keeps normalization inside the
  resource for callers that bypass this module.
  """
  @spec to_link_attrs(t(), map()) :: map()
  def to_link_attrs(%__MODULE__{} = url, params \\ %{}) do
    params
    |> Map.take([:title, :desc, :visibility, :tag_names])
    |> Map.put(:url, url.raw)
  end
end
