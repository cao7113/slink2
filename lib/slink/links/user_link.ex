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

  require Ash.Query

  admin do
    table_columns [:user_id, :link_id, :personal_note, :collected_at, :inserted_at]
    table_sortable_columns [:collected_at, :inserted_at, :updated_at]
    table_filterable_columns [:user_id, :link_id]

    create_actions [:collect]
    update_actions [:update_user_link]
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

      accept [:link_id, :personal_note, :title]

      upsert? true
      upsert_identity :unique_link_user
      upsert_fields []

      change Slink.Links.Changes.EnsureCollectible
      change Slink.Links.Changes.SetUserLinkOwner
    end

    update :update_user_link do
      description "Updates the owner's private title and note."
      require_atomic? false

      accept [:personal_note, :title]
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

    policy action([:update_user_link, :uncollect]) do
      authorize_if expr(user_id == ^actor(:id))
    end
  end

  attributes do
    uuid_primary_key :id

    attribute :title, :string do
      allow_nil? true
      public? true
      constraints max_length: 300
      description "The collector's private title override; falls back to the link title."
    end

    attribute :personal_note, :string do
      allow_nil? true
      public? true
      constraints max_length: 2000
    end

    attribute :collected_at, :utc_datetime_usec do
      allow_nil? false
      public? true
      default &DateTime.utc_now/0
      description "When the link was collected. Imported collections may set an external time."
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

  @collect_opts [:title, :personal_note]

  @doc """
  Collects an existing link for `actor`.

  The operation is idempotent: collecting an already-collected link returns the
  existing row and keeps its title and note. `:title` and `:personal_note` are
  therefore only stored when the collection row is first created.

  `:title` is the collector's private override; it can be `nil`, in which case
  presentation falls back to the link's shared title.
  """
  @spec collect(Slink.Accounts.User.t(), Ecto.UUID.t(), keyword()) ::
          {:ok, t()} | {:error, term()}
  def collect(actor, link_id, opts \\ []) do
    params =
      opts
      |> validate_collect_opts!()
      |> Map.new()
      |> Map.put(:link_id, link_id)

    __MODULE__
    |> Ash.Changeset.for_create(:collect, params, actor: actor)
    |> Ash.create(domain: Slink.Links, actor: actor)
  end

  @doc """
  Returns `{:ok, user_link}` when `actor` has collected `link_id`, `{:ok, nil}`
  otherwise.
  """
  @spec fetch(Slink.Accounts.User.t(), Ecto.UUID.t()) :: {:ok, t() | nil} | {:error, term()}
  def fetch(actor, link_id) do
    __MODULE__
    |> Ash.Query.filter(link_id == ^link_id and user_id == ^actor.id)
    |> Ash.read_one(domain: Slink.Links, authorize?: false)
  end

  @doc """
  Returns whether `actor` has already collected `link_id`.

  This is a UI hint, not a concurrency guarantee: the check runs before the
  collect action takes its link row lock, so two simultaneous requests may both
  report `false` while only one row is inserted.
  """
  @spec collected?(Slink.Accounts.User.t(), Ecto.UUID.t()) :: boolean()
  def collected?(actor, link_id) do
    case fetch(actor, link_id) do
      {:ok, %__MODULE__{}} -> true
      _ -> false
    end
  end

  defp validate_collect_opts!(opts) do
    unless Keyword.keyword?(opts) do
      raise ArgumentError, "expected a keyword list of options, got: #{inspect(opts)}"
    end

    case Keyword.keys(opts) -- @collect_opts do
      [] -> opts
      unknown -> raise ArgumentError, "unknown collect options: #{inspect(unknown)}"
    end
  end
end
