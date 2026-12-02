defmodule Slink.Links.LinkTag do
  @moduledoc """
  Join resource between links and public tags.

  Both actions are private: join rows are managed through the link's tag
  actions, never through the public API.
  """

  use Ash.Resource,
    otp_app: :slink,
    domain: Slink.Links,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshAdmin.Resource]

  admin do
    table_columns [:link_id, :tag_id, :inserted_at]
    table_filterable_columns [:link_id, :tag_id]
  end

  postgres do
    table "link_tags"
    repo Slink.Repo

    references do
      reference :link, on_delete: :delete, name: "link_tags_link_id_fkey"
      reference :tag, on_delete: :delete, name: "link_tags_tag_id_fkey"
    end
  end

  actions do
    defaults [:read]

    create :create do
      primary? true
      public? false
      accept [:link_id, :tag_id]
    end

    destroy :destroy do
      primary? true
      public? false
    end
  end

  policies do
    bypass private_action?() do
      authorize_if always()
    end

    policy action_type(:read) do
      authorize_if always()
    end
  end

  attributes do
    uuid_primary_key :id
    create_timestamp :inserted_at
  end

  relationships do
    belongs_to :link, Slink.Links.Link do
      allow_nil? false
      attribute_writable? true
    end

    belongs_to :tag, Slink.Links.Tag do
      allow_nil? false
      attribute_writable? true
    end
  end

  identities do
    identity :unique_link_tag, [:link_id, :tag_id]
  end
end
