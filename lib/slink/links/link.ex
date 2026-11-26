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
      post :create
      route :post, "/collect", :collect_from_url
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

    create_actions [:create]
    update_actions [:update_shared, :change_visibility, :set_tags]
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

    create :create do
      description "Creates a link. Requires submission eligibility or administrator access."

      accept [:url, :title, :desc, :visibility]

      argument :tag_names, {:array, :string} do
        default []
      end

      change Slink.Links.Changes.PrepareUrl
      change Slink.Links.Changes.SetSubmitter
      change Slink.Links.Changes.SetLastEditor
      change Slink.Links.Changes.SetTags
    end

    action :collect_from_url, :map do
      description "Collects a URL for the current user, creating the link when it does not exist."

      argument :url, :string, allow_nil?: false
      argument :title, :string, allow_nil?: false, constraints: [max_length: 300]

      transaction? true

      run fn input, context ->
        collect_url(input.arguments.url, input.arguments.title, context.actor)
      end
    end

    update :update_shared do
      description "Updates the title and description. Submitter or administrator only."
      require_atomic? false

      accept [:title, :desc]

      change Slink.Links.Changes.SetLastEditor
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

    policy action(:create) do
      authorize_if Slink.Links.Checks.CanSubmit
    end

    policy action(:collect_from_url) do
      authorize_if actor_present()
    end

    policy action([:update_shared, :change_visibility, :set_tags]) do
      authorize_if expr(submitter_id == ^actor(:id))
      authorize_if Slink.Admins.Checks.AdminCheck
    end

    policy action(:delete) do
      authorize_if expr(submitter_id == ^actor(:id))
      authorize_if Slink.Admins.Checks.AdminCheck
    end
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

  defp collect_url(url, title, %{id: actor_id} = actor) when is_binary(actor_id) do
    with {:ok, normalized} <- normalize_url(url),
         {:ok, link, created?} <- find_or_create_link(normalized, title, actor),
         {:ok, already_collected?} <- collect_link(link, actor) do
      {:ok,
       %{
         "link_id" => link.id,
         "url" => link.url,
         "title" => link.title,
         "created" => created?,
         "already_collected" => already_collected?
       }}
    end
  end

  defp collect_url(_url, _title, _actor) do
    {:error, Ash.Error.Forbidden.exception([])}
  end

  defp normalize_url(url) do
    case Slink.Links.UrlNormalizer.normalize(url) do
      {:ok, normalized} ->
        {:ok, normalized}

      {:error, reason} ->
        {:error,
         Ash.Error.Changes.InvalidAttribute.exception(
           field: :url,
           message: invalid_url_message(reason)
         )}
    end
  end

  defp invalid_url_message(:unsupported_scheme), do: "must use http or https"
  defp invalid_url_message(:missing_host), do: "must include a host"
  defp invalid_url_message(:whitespace), do: "must not contain whitespace"
  defp invalid_url_message(_reason), do: "is not a valid URL"

  defp find_or_create_link(%{key: key, url: url}, title, actor) do
    case lookup_link(key) do
      {:ok, nil} ->
        case create_link(url, title, actor) do
          {:ok, link} ->
            {:ok, link, true}

          {:error, error} ->
            # A concurrent request may have created the same URL between the
            # lookup and the insert; reuse that row instead of surfacing a
            # unique constraint error.
            case lookup_link(key) do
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

  defp lookup_link(key) do
    __MODULE__
    |> Ash.Query.filter(url_key == ^key)
    |> Ash.read_one(domain: Slink.Links, authorize?: false)
  end

  defp create_link(url, title, actor) do
    __MODULE__
    |> Ash.Changeset.for_create(:create, %{url: url, title: title}, actor: actor)
    |> Ash.create(domain: Slink.Links, actor: actor)
  end

  defp collect_link(%{id: link_id}, actor) do
    already_collected? =
      Slink.Links.UserLink
      |> Ash.Query.filter(link_id == ^link_id and user_id == ^actor.id)
      |> Ash.read_one(domain: Slink.Links, authorize?: false)
      |> case do
        {:ok, %Slink.Links.UserLink{}} -> true
        _ -> false
      end

    case Slink.Links.UserLink
         |> Ash.Changeset.for_create(:collect, %{link_id: link_id}, actor: actor)
         |> Ash.create(domain: Slink.Links, actor: actor) do
      {:ok, _user_link} -> {:ok, already_collected?}
      {:error, error} -> {:error, error}
    end
  end
end
