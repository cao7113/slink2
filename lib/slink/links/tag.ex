defmodule Slink.Links.Tag do
  @moduledoc """
  A shared tag. Names live in a single global namespace and are compared
  case-insensitively through the `citext` column type.

  Tags are created as a side effect of editing a link. There is no public
  create action: only the owning link's `set_tags`/`create` flows reach
  `find_or_create/1`. Administrators may rename a tag, including changing
  only its casing (`"ai"` -> `"AI"`), so a shared display name can be
  standardized.
  """

  use Ash.Resource,
    otp_app: :slink,
    domain: Slink.Links,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshAdmin.Resource]

  admin do
    label_field :name
    table_columns [:name, :inserted_at]
    table_sortable_columns [:name, :inserted_at]
    table_filterable_columns [:name]

    update_actions [:update]
  end

  postgres do
    table "tags"
    repo Slink.Repo
  end

  actions do
    defaults [:read]

    create :find_or_create do
      description "Finds an existing tag by name or creates one."
      public? false

      accept [:name]

      upsert? true
      upsert_identity :unique_name
      upsert_fields []
    end

    update :update do
      description "Renames a tag, including a change of casing only. Administrators only."
      require_atomic? false

      argument :name, :ci_string do
        allow_nil? false
        description "New display name; the given casing is preserved."
      end

      change Slink.Links.Changes.SetTagName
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

    attribute :name, :ci_string do
      allow_nil? false
      public? true
      description "Display name; uniqueness is case-insensitive."
    end

    create_timestamp :inserted_at
  end

  identities do
    identity :unique_name, [:name]
  end

  @doc false
  @spec find_or_create(String.t()) :: {:ok, t()} | {:error, term()}
  def find_or_create(name) when is_binary(name) do
    __MODULE__
    |> Ash.Changeset.for_create(:find_or_create, %{name: name})
    |> Ash.create(domain: Slink.Links, authorize?: false)
  end
end
