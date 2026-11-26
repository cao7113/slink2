defmodule Slink.Links.UserLink do
  @moduledoc """
  A user's personal collection of a public link, including the private note.

  `collect` is idempotent: collecting an already-collected public link returns
  the existing row and keeps the note. Only the owner may edit the note or
  uncollect. Rows are hard-deleted, and are removed automatically when their
  link is hard-deleted.
  """

  use Ash.Resource,
    otp_app: :slink,
    domain: Slink.Links,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshAdmin.Resource]

  admin do
    table_columns [:user_id, :link_id, :personal_note, :favor_at, :inserted_at]
    table_sortable_columns [:favor_at, :inserted_at, :updated_at]
    table_filterable_columns [:user_id, :link_id]

    create_actions [:collect]
    update_actions [:update_personal]
    destroy_actions [:uncollect]
  end

  postgres do
    table "user_links"
    repo Slink.Repo

    references do
      reference :link, on_delete: :delete, name: "user_links_link_id_fkey"
      reference :user, on_delete: :delete, name: "user_links_user_id_fkey"
    end
  end

  actions do
    defaults [:read]

    create :collect do
      description "Collects a public link. Idempotent for the same user and link."

      accept [:link_id]

      upsert? true
      upsert_identity :unique_link_user
      upsert_fields []

      change Slink.Links.Changes.EnsureCollectible
      change Slink.Links.Changes.SetUserLinkOwner
    end

    update :update_personal do
      description "Updates the owner's private note."
      require_atomic? false

      accept [:personal_note]
    end

    destroy :uncollect do
      description "Removes the owner's collection."
      require_atomic? false
    end
  end

  policies do
    policy action_type(:read) do
      authorize_if expr(user_id == ^actor(:id))
      authorize_if Slink.Admins.Checks.AdminCheck
    end

    policy action(:collect) do
      authorize_if actor_present()
    end

    policy action([:update_personal, :uncollect]) do
      authorize_if expr(user_id == ^actor(:id))
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :personal_note, :string do
      allow_nil? true
      public? true
      constraints max_length: 2000
    end

    attribute :favor_at, :utc_datetime_usec do
      allow_nil? false
      public? true
      default &DateTime.utc_now/0
      description "When the link was collected."
    end

    create_timestamp :inserted_at
    update_timestamp :updated_at
  end

  relationships do
    belongs_to :link, Slink.Links.Link do
      allow_nil? false
      attribute_writable? true
    end

    belongs_to :user, Slink.Accounts.User do
      allow_nil? false
      attribute_writable? true
    end
  end

  identities do
    identity :unique_link_user, [:link_id, :user_id]
  end
end
