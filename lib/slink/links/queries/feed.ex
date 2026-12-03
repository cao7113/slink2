defmodule Slink.Links.Queries.Feed do
  @moduledoc """
  Read-only composition for the merged home feed.

  One row is a `Link` plus the current actor's `UserLink` (which may be absent).
  The read goes through `Link.read_feed/1`, so the Link and UserLink policies
  decide what is visible; `scope` only narrows that further:

    * `:all` - everything the actor may see, including their own private links;
    * `:collected` - only links the actor has collected (including their own
      private links they collected);
    * `:uncollected` - links the actor may see but has not collected;
    * `:mine` - links the actor submitted, private ones included.

  Guests have no personal layer: identity scopes fall back to `:all`, and no
  `user_links` are queried (I3).

  This module is downstream of `Slink.Links`: it composes reads, it is not
  called by the domain facade, and it never writes.
  """

  require Ash.Query

  alias Slink.Links.Link
  alias Slink.Links.Queries.FeedItem
  alias Slink.Links.UserLink

  @default_page_size 20
  @max_q_length 100
  @scopes [:all, :collected, :uncollected, :pinned, :mine]
  @scope_names %{
    "all" => :all,
    "collected" => :collected,
    "uncollected" => :uncollected,
    "pinned" => :pinned,
    "mine" => :mine
  }
  @sort_names %{
    "updated" => :updated,
    "collected" => :collected,
    "pinned" => :pinned,
    "submitted" => :submitted
  }
  @directions [:asc, :desc]
  @direction_names %{"asc" => :asc, "desc" => :desc}

  @doc """
  Normalizes feed URL params for the same actor.

  Returns `%{scope, sort, direction, tags, site, q}` with the same whitelist
  and fallbacks as `page/3`, so UI controls and the query agree on params.
  Blank tags/site/q are ignored; `site` is downcased and `q` is trimmed and
  capped at #{@max_q_length} characters. `tag` accepts a legacy single value
  or a list of selected tag names.
  """
  @spec normalize(Slink.Accounts.User.t() | nil, map() | keyword()) ::
          %{
            scope: atom(),
            sort: atom(),
            direction: :asc | :desc,
            tags: [String.t()],
            site: String.t() | nil,
            q: String.t() | nil
          }
  def normalize(actor, params) do
    scope = normalize_scope(param(params, :scope), actor)
    sort = normalize_sort(param(params, :sort), scope)
    direction = normalize_direction(param(params, :direction))

    tags =
      [param(params, :tag), param(params, :tags)]
      |> Enum.flat_map(&normalize_tags/1)
      |> Enum.uniq_by(&String.downcase/1)

    %{
      scope: scope,
      sort: sort,
      direction: direction,
      tags: tags,
      site: normalize_site(param(params, :site)),
      q: normalize_q(param(params, :q))
    }
  end

  @doc """
  Returns one page of the merged link feed for `actor`.

  `params` accepts `:scope`, `:sort`, `:page`, `:tag` (a string or list),
  `:tags`, `:site` and `:q` (atom or string keys; unknown values fall back to
  the scope defaults), and `:direction` (`:asc` or `:desc`, default `:desc`).
  All selected tags must match. `:sort` is
  `:updated` (default), `:collected` (only valid with `:collected`),
  `:pinned` (only valid with `:pinned`) or `:submitted` (default for `:mine`).
  `:tag` matches a public tag name,
  `:site` matches a host, and `:q` is a case-insensitive match on title, URL
  or description. `opts` accepts `:page_size`.

  Returns `{:ok, items, more?}`, where `more?` is true when another page exists,
  or `{:error, reason}`.
  """
  @spec page(Slink.Accounts.User.t() | nil, map() | keyword(), keyword()) ::
          {:ok, [FeedItem.t()], boolean()} | {:error, term()}
  def page(actor, params \\ %{}, opts \\ []) do
    %{scope: scope, sort: sort, direction: direction, tags: tags, site: site, q: q} =
      normalize(actor, params)

    page = normalize_page(param(params, :page))
    page_size = Keyword.get(opts, :page_size, @default_page_size)

    case scope do
      :collected -> read_collected_page(actor, sort, direction, tags, site, q, page, page_size)
      :pinned -> read_pinned_page(actor, sort, direction, tags, site, q, page, page_size)
      _scope -> read_links_page(actor, scope, sort, direction, tags, site, q, page, page_size)
    end
  end

  @doc """
  Reads a single feed item by link id.

  Used for in-place updates after collect/uncollect and, later, the detail
  panel. Returns `{:ok, nil}` when the actor may not read the link.
  """
  @spec item(Slink.Accounts.User.t() | nil, Ecto.UUID.t(), FeedItem.sort()) ::
          {:ok, FeedItem.t() | nil} | {:error, term()}
  def item(actor, link_id, sort \\ :updated) do
    query =
      Link
      |> Ash.Query.filter(id == ^link_id)
      |> Ash.Query.load([:site, :tags])
      |> maybe_load_my_user_links(actor)

    case Ash.read_one(query, domain: Slink.Links, actor: actor) do
      {:ok, nil} -> {:ok, nil}
      {:ok, link} -> {:ok, FeedItem.from_link(link, actor, sort)}
      {:error, error} -> {:error, error}
    end
  end

  defp read_links_page(actor, scope, sort, direction, tags, site, q, page, page_size) do
    # Preparations run in `for_read/4`, so the actor must be present here (not
    # only on `Ash.read/2`) or `read_feed` would see a guest.
    query =
      Link
      |> Ash.Query.for_read(
        :read_feed,
        %{scope: scope, tags: tags, site: site, q: q},
        actor: actor
      )
      |> Ash.Query.load([:site, :tags])
      |> maybe_load_my_user_links(actor)
      |> Ash.Query.sort(link_sort_keys(sort, direction), prepend?: true)

    with {:ok, links, more?} <- read_page(query, actor, page, page_size) do
      {:ok, Enum.map(links, &FeedItem.from_link(&1, actor, sort)), more?}
    end
  end

  # `sort=collected` is only meaningful on the actor's own rows, so this form
  # uses `UserLink` as the base and loads the shared side.
  defp read_collected_page(actor, sort, direction, tags, site, q, page, page_size) do
    query =
      UserLink
      |> Ash.Query.filter(user_id == ^actor.id)
      |> Ash.Query.filter(not is_nil(collected_at))
      |> filter_collected(tags, site, q)
      |> Ash.Query.load(link: [:site, :tags])
      |> Ash.Query.sort(user_link_sort_keys(sort, direction))

    with {:ok, user_links, more?} <- read_page(query, actor, page, page_size) do
      {:ok, Enum.map(user_links, &FeedItem.from_user_link(&1, actor, sort)), more?}
    end
  end

  defp read_pinned_page(actor, sort, direction, tags, site, q, page, page_size) do
    query =
      UserLink
      |> Ash.Query.filter(user_id == ^actor.id)
      |> Ash.Query.filter(not is_nil(pinned_at))
      |> filter_collected(tags, site, q)
      |> Ash.Query.load(link: [:site, :tags])
      |> Ash.Query.sort(user_link_sort_keys(sort, direction))

    with {:ok, user_links, more?} <- read_page(query, actor, page, page_size) do
      {:ok, Enum.map(user_links, &FeedItem.from_user_link(&1, actor, sort)), more?}
    end
  end

  # Guest: never query `user_links` (I3).
  defp maybe_load_my_user_links(query, nil), do: query

  defp maybe_load_my_user_links(query, actor) do
    my_user_links = Ash.Query.filter(UserLink, user_id == ^actor.id)

    Ash.Query.load(query, user_links: my_user_links)
  end

  defp read_page(query, actor, page, page_size) do
    query =
      query
      |> Ash.Query.limit(page_size + 1)
      |> Ash.Query.offset(page * page_size)

    case Ash.read(query, domain: Slink.Links, actor: actor) do
      {:ok, results} -> {:ok, Enum.take(results, page_size), length(results) > page_size}
      {:error, error} -> {:error, error}
    end
  end

  defp link_sort_keys(:updated, direction),
    do: [updated_at: direction, id: direction]

  defp link_sort_keys(:submitted, direction),
    do: [inserted_at: direction, id: direction]

  # Not reachable: collected scope uses `read_collected_page/4`.
  defp link_sort_keys(_sort, direction), do: link_sort_keys(:updated, direction)

  defp user_link_sort_keys(:collected, direction),
    do: [collected_at: direction, id: direction]

  defp user_link_sort_keys(:pinned, direction),
    do: [pinned_at: direction, id: direction]

  defp user_link_sort_keys(:updated, direction),
    do: [{"link.updated_at", direction}, {"link.id", direction}]

  defp user_link_sort_keys(:submitted, direction),
    do: [{"link.inserted_at", direction}, {"link.id", direction}]

  # Form B filters on the loaded shared side. `:collected` never reaches the
  # Link-based `read_feed`, so these mirror its tag/site/q filters through the
  # `link` relationship.
  defp filter_collected(query, tags, site, q) do
    query
    |> collected_tag_filters(tags)
    |> collected_site_filter(site)
    |> collected_q_filter(q)
  end

  defp collected_tag_filters(query, tags) do
    Enum.reduce(tags, query, fn tag, query ->
      Ash.Query.filter(query, exists(link.tags, name == ^tag))
    end)
  end

  defp collected_site_filter(query, nil), do: query

  defp collected_site_filter(query, site) do
    Ash.Query.filter(query, link.site.host == ^site)
  end

  defp collected_q_filter(query, nil), do: query

  defp collected_q_filter(query, q) do
    pattern = "%" <> escape_like(q) <> "%"

    Ash.Query.filter(
      query,
      fragment("? ILIKE ?", link.title, ^pattern) or
        fragment("? ILIKE ?", link.url, ^pattern) or
        fragment("? ILIKE ?", link.desc, ^pattern)
    )
  end

  defp escape_like(value) do
    value
    |> String.replace("\\", "\\\\")
    |> String.replace("%", "\\%")
    |> String.replace("_", "\\_")
  end

  defp normalize_tags(tags) when is_list(tags) do
    Enum.flat_map(tags, fn tag ->
      case normalize_tag(tag) do
        nil -> []
        normalized -> [normalized]
      end
    end)
  end

  defp normalize_tags(tag) do
    case normalize_tag(tag) do
      nil -> []
      normalized -> [normalized]
    end
  end

  defp normalize_tag(tag) when is_binary(tag) do
    case String.trim(tag) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp normalize_tag(_tag), do: nil

  defp normalize_site(site) when is_binary(site) do
    case site |> String.trim() |> String.downcase() do
      "" -> nil
      normalized -> normalized
    end
  end

  defp normalize_site(_site), do: nil

  defp normalize_q(q) when is_binary(q) do
    case q |> String.trim() |> String.slice(0, @max_q_length) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp normalize_q(_q), do: nil

  defp normalize_scope(_scope, nil), do: :all

  defp normalize_scope(scope, _actor) do
    case coerce_scope(scope) do
      scope when scope in @scopes -> scope
      _invalid -> :all
    end
  end

  defp coerce_scope(scope) when scope in @scopes, do: scope
  defp coerce_scope(scope) when is_binary(scope), do: Map.get(@scope_names, scope)
  defp coerce_scope(_scope), do: nil

  defp normalize_sort(sort, scope) do
    case coerce_sort(sort) do
      :collected when scope == :collected -> :collected
      :pinned when scope == :pinned -> :pinned
      sort when sort in [:updated, :submitted] -> sort
      _invalid_or_unavailable -> default_sort(scope)
    end
  end

  defp normalize_direction(direction) when direction in @directions, do: direction

  defp normalize_direction(direction) when is_binary(direction),
    do: Map.get(@direction_names, direction, :desc)

  defp normalize_direction(_direction), do: :desc

  defp coerce_sort(sort) when sort in [:updated, :collected, :pinned, :submitted], do: sort
  defp coerce_sort(sort) when is_binary(sort), do: Map.get(@sort_names, sort)
  defp coerce_sort(_sort), do: nil

  defp default_sort(:collected), do: :collected
  defp default_sort(:pinned), do: :pinned
  defp default_sort(:mine), do: :submitted
  defp default_sort(_scope), do: :updated

  defp normalize_page(page) when is_integer(page) and page >= 0, do: page

  defp normalize_page(page) when is_binary(page) do
    case Integer.parse(page) do
      {page, ""} when page >= 0 -> page
      _invalid -> 0
    end
  end

  defp normalize_page(_page), do: 0

  defp param(params, key) when is_list(params), do: Keyword.get(params, key)

  defp param(params, key) when is_map(params),
    do: Map.get(params, key) || Map.get(params, to_string(key))

  defp param(_params, _key), do: nil
end
