defmodule Slink.Links.Link do
  @moduledoc """
  The single shared record for a URL.

  A URL has at most one link row, including private rows. The raw URL is stored
  for display; `url_key` is the normalized identity used by the unique
  constraint. Only the submitter or an administrator may edit shared fields,
  change visibility, or delete the link, and `submitter_id` is immutable.

  Visibility rules:

    * `public` links are readable by everyone
    * `private` links are readable only by their submitter and administrators
    * `public -> private` is rejected while other users have collected the link
    * deletion is a hard delete; `user_links` and `link_tags` cascade
  """

  use Ash.Resource,
    otp_app: :slink,
    domain: Slink.Links,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshAdmin.Resource, AshJsonApi.Resource]

  require Ash.Query

  json_api do
    type "link"

    routes do
      base "/links"

      index :read_public
      post :submit
    end
  end

  admin do
    label_field :title

    table_columns [
      :title,
      :url,
      :visibility,
      :submitter_id,
      :last_editor_id,
      :site_id,
      :inserted_at
    ]

    table_sortable_columns [:title, :visibility, :inserted_at, :updated_at]
    table_filterable_columns [:title, :url, :visibility, :submitter_id]

    create_actions [:submit]
    update_actions [:update_link, :change_visibility, :set_tags]
    destroy_actions [:delete]
  end

  postgres do
    table "links"
    repo Slink.Repo

    references do
      reference :submitter, on_delete: :restrict, name: "links_submitter_id_fkey"
      reference :last_editor, on_delete: :restrict, name: "links_last_editor_id_fkey"
      reference :site, on_delete: :nilify, name: "links_site_id_fkey"
    end

    check_constraints do
      check_constraint :visibility, "links_visibility_check",
        check: "visibility IN ('public', 'private')",
        message: "must be public or private"
    end
  end

  actions do
    defaults [:read]

    read :read_public do
      description "Public links only."
      filter expr(visibility == :public)
    end

    read :read_owned do
      description "Links submitted by the current actor."
      filter expr(submitter_id == ^actor(:id))
    end

    read :read_feed do
      description """
      The merged link feed. `scope` narrows the rows the actor may see:
      `:all` (everything the actor can see), `:collected`, `:uncollected`,
      `:pinned` and `:mine`. Guests always fall back to `:all`.
      """

      argument :scope, :atom do
        allow_nil? false
        default :all
        constraints one_of: [:all, :collected, :uncollected, :pinned, :mine]
      end

      argument :tag, :string do
        allow_nil? true
        description "Only links carrying this public tag."
      end

      argument :tags, {:array, :string} do
        default []
        description "Only links carrying all of these public tags."
      end

      argument :site, :string do
        allow_nil? true
        description "Only links on this host."
      end

      argument :q, :string do
        allow_nil? true
        description "Case-insensitive match on title, URL or description."
      end

      prepare fn query, context ->
        scope = Ash.Query.get_argument(query, :scope)
        actor_id = context.actor && context.actor.id
        tag = Ash.Query.get_argument(query, :tag)
        tags = Ash.Query.get_argument(query, :tags) || []
        site = Ash.Query.get_argument(query, :site)
        q = Ash.Query.get_argument(query, :q)

        query
        |> scope_filter(actor_id, scope)
        |> tag_filter(tag)
        |> tag_filters(tags)
        |> site_filter(site)
        |> q_filter(q)
      end
    end

    create :submit do
      primary? true
      description "Submits a link. Requires submission eligibility or administrator access."

      accept [:url, :title, :desc, :visibility]

      argument :tag_names, {:array, :string} do
        default []
      end

      argument :parsed_url, :term do
        allow_nil? true
        public? false

        description """
        Internal: an already parsed `Slink.Links.Url`, passed by
        `Slink.Links.submit_link/3` so `PrepareUrl` does not normalize twice.
        """
      end

      change Slink.Links.Changes.PrepareUrl
      change Slink.Links.Changes.DeriveTitle
      change Slink.Links.Changes.SetSubmitter
      change Slink.Links.Changes.SetLastEditor
      change Slink.Links.Changes.SetTags
    end

    update :update_link do
      description "Updates the title, description, and tags. Submitter or administrator only."
      require_atomic? false

      accept [:title, :desc]

      argument :tag_names, {:array, :string}

      change Slink.Links.Changes.SetLastEditor
      change Slink.Links.Changes.SetTags
    end

    update :change_visibility do
      description "Changes public/private visibility. Submitter or administrator only."
      require_atomic? false

      accept [:visibility]

      change Slink.Links.Changes.SetLastEditor
      change Slink.Links.Changes.EnsureVisibilityChange
    end

    update :set_tags do
      description "Replaces the link's public tags. Submitter or administrator only."
      require_atomic? false

      argument :tag_names, {:array, :string}, allow_nil?: false

      change Slink.Links.Changes.SetLastEditor
      change Slink.Links.Changes.SetTags
    end

    destroy :delete do
      description "Hard-deletes a link. Submitter without other collectors, or administrator."
      require_atomic? false

      change Slink.Links.Changes.EnsureDeletable
    end
  end

  policies do
    policy action_type(:read) do
      authorize_if expr(visibility == :public)
      authorize_if expr(submitter_id == ^actor(:id))
      authorize_if Slink.Admins.Checks.AdminCheck
    end

    policy action(:submit) do
      authorize_if Slink.Links.Checks.CanSubmit
    end

    policy action([:update_link, :change_visibility, :set_tags]) do
      authorize_if expr(submitter_id == ^actor(:id))
      authorize_if Slink.Admins.Checks.AdminCheck
    end

    policy action(:delete) do
      authorize_if expr(submitter_id == ^actor(:id))
      authorize_if Slink.Admins.Checks.AdminCheck
    end
  end

  # Latest first by default for every read action, so the admin table, JSON API
  # indexes, and LiveView lists agree without each caller repeating a sort.
  #
  # `default_sort` only applies when the caller has not set a sort, so callers
  # can still order by `title`, `inserted_at`, etc. `id` is the tiebreaker to
  # keep pagination stable when several rows share the same `updated_at`.
  #
  # If one read action needs a different default (or no default), move this
  # preparation to the actions that do want it and use an explicit `sort` in
  # that action instead. There is no index on `(updated_at, id)` yet; add one
  # if listing large link tables becomes hot.
  preparations do
    prepare build(default_sort: [updated_at: :desc, id: :desc])
  end

  attributes do
    uuid_primary_key :id

    attribute :url, :string do
      allow_nil? false
      public? true
      constraints max_length: 2048
      description "The URL exactly as submitted."
    end

    attribute :url_key, :string do
      allow_nil? false
      public? false
      description "Normalized identity used for the global unique constraint."
    end

    attribute :title, :string do
      allow_nil? false
      public? true
      constraints max_length: 300
    end

    attribute :desc, :string do
      allow_nil? true
      public? true
      constraints max_length: 5000
      description "Shared description."
    end

    attribute :visibility, :atom do
      allow_nil? false
      public? true
      default :public
      constraints one_of: [:public, :private]
    end

    create_timestamp :inserted_at
    update_timestamp :updated_at
  end

  relationships do
    belongs_to :submitter, Slink.Accounts.User do
      allow_nil? false
      attribute_writable? false
    end

    belongs_to :last_editor, Slink.Accounts.User do
      allow_nil? false
      attribute_writable? false
    end

    belongs_to :site, Slink.Links.Site do
      allow_nil? true
      attribute_writable? false
    end

    has_many :link_tags, Slink.Links.LinkTag do
      destination_attribute :link_id
      public? false
    end

    many_to_many :tags, Slink.Links.Tag do
      through Slink.Links.LinkTag
      source_attribute_on_join_resource :link_id
      destination_attribute_on_join_resource :tag_id
    end

    has_many :user_links, Slink.Links.UserLink do
      destination_attribute :link_id
    end
  end

  identities do
    identity :unique_url_key, [:url_key]
  end

  # Row visibility already comes from the read policy (public or own private).
  # `scope` only layers actor-relative collection filters on top of it, so a
  # guest has no personal layer and every scope degrades to `:all`. The
  # `exists` subqueries are authorized against `UserLink` as usual, which keeps
  # other users' collections out of the count (I2).
  defp tag_filter(query, tag) when tag in [nil, ""], do: query

  defp tag_filter(query, tag) do
    Ash.Query.filter(query, exists(tags, name == ^tag))
  end

  defp tag_filters(query, selected_tags) do
    Enum.reduce(selected_tags, query, fn tag, query ->
      Ash.Query.filter(query, exists(tags, name == ^tag))
    end)
  end

  defp site_filter(query, site) when site in [nil, ""], do: query

  defp site_filter(query, site) do
    Ash.Query.filter(query, site.host == ^site)
  end

  defp q_filter(query, q) when q in [nil, ""], do: query

  defp q_filter(query, q) do
    pattern = "%" <> escape_like(q) <> "%"

    Ash.Query.filter(
      query,
      fragment("? ILIKE ?", title, ^pattern) or
        fragment("? ILIKE ?", url, ^pattern) or
        fragment("? ILIKE ?", desc, ^pattern)
    )
  end

  defp escape_like(value) do
    value
    |> String.replace("\\", "\\\\")
    |> String.replace("%", "\\%")
    |> String.replace("_", "\\_")
  end

  defp scope_filter(query, _actor_id, :all), do: query
  defp scope_filter(query, nil, _scope), do: query

  defp scope_filter(query, actor_id, :collected) do
    Ash.Query.filter(query, exists(user_links, user_id == ^actor_id and not is_nil(collected_at)))
  end

  defp scope_filter(query, actor_id, :uncollected) do
    Ash.Query.filter(
      query,
      not exists(user_links, user_id == ^actor_id and not is_nil(collected_at))
    )
  end

  defp scope_filter(query, actor_id, :pinned) do
    Ash.Query.filter(query, exists(user_links, user_id == ^actor_id and not is_nil(pinned_at)))
  end

  defp scope_filter(query, actor_id, :mine) do
    Ash.Query.filter(query, submitter_id == ^actor_id)
  end
end
