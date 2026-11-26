defmodule Slink.Links.Site do
  @moduledoc """
  A site derived from link URLs.

  `host` is normalized (lowercase, no trailing dot, no leading `www.`, and with
  a non-default port when present). Sites are never deleted with their links;
  they remain as stable aggregation points for public link pages.
  """

  use Ash.Resource,
    otp_app: :slink,
    domain: Slink.Links,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshAdmin.Resource]

  admin do
    label_field :host
    table_columns [:host, :name, :url, :favicon_url, :inserted_at]
    table_sortable_columns [:host, :name, :inserted_at]
    table_filterable_columns [:host, :name]
  end

  postgres do
    table "sites"
    repo Slink.Repo
  end

  actions do
    defaults [:read]

    create :upsert do
      description "Finds or creates the site for a normalized URL origin."
      public? false

      accept [:host, :name, :url, :favicon_url]

      upsert? true
      upsert_identity :unique_host
      upsert_fields []
    end

    update :update do
      description "Updates editorial site metadata. Administrators only."
      require_atomic? false
      accept [:name, :url, :favicon_url]
    end
  end

  policies do
    bypass private_action?() do
      authorize_if always()
    end

    policy action_type(:read) do
      authorize_if always()
    end

    policy action(:update) do
      authorize_if Slink.Admins.Checks.AdminCheck
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :host, :string do
      allow_nil? false
      public? true
      description "Normalized host, including a non-default port when present."
    end

    attribute :name, :string do
      allow_nil? false
      public? true
    end

    attribute :url, :string do
      allow_nil? true
      public? true
    end

    attribute :favicon_url, :string do
      allow_nil? true
      public? true
    end

    create_timestamp :inserted_at
    update_timestamp :updated_at
  end

  relationships do
    has_many :links, Slink.Links.Link do
      destination_attribute :site_id
    end
  end

  identities do
    identity :unique_host, [:host]
  end
end
