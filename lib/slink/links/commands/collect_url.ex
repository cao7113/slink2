defmodule Slink.Links.Commands.CollectUrl do
  @moduledoc """
  Collects a URL for a user: normalizes the URL, reuses or creates the `Link`,
  and writes the collector's `UserLink`.

  Cross-resource orchestration and the transaction boundary live here. Link and
  UserLink invariants (submission eligibility, collectability, ownership) stay
  in their resource actions, and authorization is still enforced by resource
  policies.
  """

  alias Slink.Links
  alias Slink.Links.UrlNormalizer

  # Accepted top-level opts for the structured API
  @opts [:link_params, :user_link_params]
  # Legacy flat opts (kept for backward compatibility)
  @legacy_link_opts [:title, :desc, :tag_names]
  @legacy_user_link_opts [:personal_note]
  @legacy_opts @legacy_link_opts ++ @legacy_user_link_opts

  @type user_link_info :: %{
          id: Ecto.UUID.t(),
          title: String.t() | nil,
          personal_note: String.t() | nil,
          favor_at: DateTime.t()
        }

  @type action :: :created | :collected | :already_collected

  @type result :: %{
          link_id: Ecto.UUID.t(),
          url: String.t(),
          title: String.t(),
          action: action(),
          # kept for backward compatibility
          created: boolean(),
          already_collected: boolean(),
          user_link: user_link_info()
        }

  @doc """
  Collects `url` for `actor`.

  ## Structured options (preferred)

    * `:link_params` - map of shared link attributes applied only when the link
      is created: `:title`, `:desc`, `:tag_names`
    * `:user_link_params` - map of personal attributes for the collector's
      `UserLink`: `:title`, `:personal_note`

  ## Legacy flat options (deprecated, kept for backward compatibility)

    * `:title` - seeds the shared title on create; stored as the collector's
      private title override
    * `:desc` - shared description, applied only on create
    * `:tag_names` - public tag names, applied only on create
    * `:personal_note` - private note, stored only on first collection

  Returns the link summary plus the collector's `UserLink`. When the user has
  already collected the link, the existing row is returned unchanged and
  `action` is `:already_collected`.
  """
  @spec run(Slink.Accounts.User.t(), String.t(), keyword()) ::
          {:ok, result()} | {:error, term()}
  def run(actor, url, opts \\ [])

  def run(%{id: actor_id} = actor, url, opts) when is_binary(actor_id) do
    params =
      opts
      |> validate_opts!()
      |> normalize_opts()
      |> Map.put(:url, url)

    Slink.Repo.transaction(fn ->
      case collect(actor, params) do
        {:ok, result} -> result
        {:error, error} -> Slink.Repo.rollback(error)
      end
    end)
  end

  def run(_actor, _url, _opts) do
    {:error, Ash.Error.Forbidden.exception([])}
  end

  defp collect(actor, params) do
    with {:ok, normalized} <- UrlNormalizer.normalize_for_changeset(params.url),
         {:ok, link, created?} <- find_or_create_link(normalized, link_attrs(params), actor) do
      collect_user_link(actor, link, created?, params)
    end
  end

  defp collect_user_link(actor, link, created?, params) do
    case existing_user_link(actor, link, created?) do
      {:ok, user_link} when not is_nil(user_link) ->
        {:ok, result(link, user_link, created?, true)}

      {:ok, nil} ->
        with {:ok, user_link} <- Links.collect_link(actor, link.id, user_link_opts(params)) do
          {:ok, result(link, user_link, created?, false)}
        end

      {:error, error} ->
        {:error, error}
    end
  end

  # A link created by this call cannot have been collected already, so the
  # status query is skipped for that branch.
  defp existing_user_link(_actor, _link, true), do: {:ok, nil}
  defp existing_user_link(actor, link, false), do: Links.get_user_link(actor, link.id)

  defp result(link, user_link, created?, already_collected?) do
    action =
      cond do
        created? -> :created
        already_collected? -> :already_collected
        true -> :collected
      end

    %{
      link_id: link.id,
      url: link.url,
      title: link.title,
      action: action,
      created: created?,
      already_collected: already_collected?,
      user_link: %{
        id: user_link.id,
        title: user_link.title,
        personal_note: user_link.personal_note,
        favor_at: user_link.favor_at
      }
    }
  end

  defp link_attrs(params) do
    link_p = Map.get(params, :link_params, %{})
    Map.take(params, [:url]) |> Map.merge(Map.take(link_p, [:title, :desc, :tag_names]))
  end

  defp user_link_opts(params) do
    user_link_p = Map.get(params, :user_link_params, %{})

    user_link_p
    |> Map.take([:title, :personal_note])
    |> Map.to_list()
  end

  # Normalize legacy flat opts into the structured form.
  # If :link_params / :user_link_params are already present they take priority.
  defp normalize_opts(opts) when is_list(opts) do
    map = Map.new(opts)

    link_params =
      map
      |> Map.get(:link_params, %{})
      |> then(fn p ->
        legacy = Map.take(map, @legacy_link_opts)
        Map.merge(legacy, p)
      end)

    user_link_params =
      map
      |> Map.get(:user_link_params, %{})
      |> then(fn p ->
        legacy = Map.take(map, @legacy_user_link_opts)
        # For :title: only copy to user_link if not already present in user_link_params
        legacy_title = if Map.has_key?(map, :title), do: %{title: map.title}, else: %{}
        Map.merge(legacy_title, legacy) |> Map.merge(p)
      end)

    %{link_params: link_params, user_link_params: user_link_params}
  end

  defp find_or_create_link(%{key: key}, attrs, actor) do
    case Links.get_link_by_url_key(key) do
      {:ok, nil} ->
        case Links.submit_link(actor, attrs) do
          {:ok, link} ->
            {:ok, link, true}

          {:error, error} ->
            # A concurrent request may have created the same URL between the
            # lookup and the insert; reuse that row instead of surfacing a
            # unique constraint error.
            case Links.get_link_by_url_key(key) do
              {:ok, nil} -> {:error, error}
              {:ok, link} -> {:ok, link, false}
              {:error, lookup_error} -> {:error, lookup_error}
            end
        end

      {:ok, link} ->
        {:ok, link, false}

      {:error, error} ->
        {:error, error}
    end
  end

  defp validate_opts!(opts) do
    unless Keyword.keyword?(opts) do
      raise ArgumentError, "expected a keyword list of options, got: #{inspect(opts)}"
    end

    allowed = @opts ++ @legacy_opts

    case Keyword.keys(opts) -- allowed do
      [] -> opts
      unknown -> raise ArgumentError, "unknown collect options: #{inspect(unknown)}"
    end
  end
end
