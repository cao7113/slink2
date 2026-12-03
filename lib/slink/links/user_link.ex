defmodule Slink.Links.UserLink do
  @moduledoc """
  A user's personal relationship with a link, including collection, pin, and private fields.

  A row records the user's personal relationship with a link. Collection and
  pinning are independent states stored in `collected_at` and `pinned_at`.
  Uncollecting clears the collection timestamp without deleting other personal
  state. Rows are removed automatically when their link is hard-deleted.
  """

  use Ash.Resource,
    otp_app: :slink,
    domain: Slink.Links,
    data_layer: AshPostgres.DataLayer,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshAdmin.Resource]

  require Ash.Query

  admin do
    table_columns [:user_id, :link_id, :personal_note, :collected_at, :pinned_at, :inserted_at]
    table_sortable_columns [:collected_at, :pinned_at, :inserted_at, :updated_at]
    table_filterable_columns [:user_id, :link_id]

    create_actions [:collect, :pin]
    update_actions [:update_user_link, :mark_collected, :mark_pinned, :uncollect, :unpin]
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
      change {Slink.Links.Changes.SetUserLinkTimestamp, attribute: :collected_at, mode: :create}
      change Slink.Links.Changes.SetUserLinkOwner
    end

    create :pin do
      description "Pins a public link for the current user. Idempotent for the same user and link."

      accept [:link_id]

      upsert? true
      upsert_identity :unique_link_user
      upsert_fields []

      change Slink.Links.Changes.EnsureCollectible
      change {Slink.Links.Changes.SetUserLinkTimestamp, attribute: :pinned_at, mode: :create}
      change Slink.Links.Changes.SetUserLinkOwner
    end

    update :update_user_link do
      description "Updates the owner's private title and note."
      require_atomic? false

      accept [:personal_note, :title]
    end

    update :mark_collected do
      description "Marks an existing personal link as collected and refreshes its last collection timestamp."
      require_atomic? false
      transaction? true

      change {Slink.Links.Changes.SetUserLinkTimestamp, attribute: :collected_at, mode: :refresh}
    end

    update :mark_pinned do
      description "Marks an existing personal link as pinned without overwriting its first timestamp."
      require_atomic? false
      transaction? true

      change {Slink.Links.Changes.SetUserLinkTimestamp, attribute: :pinned_at, mode: :ensure}
    end

    update :uncollect do
      description "Clears the owner's collection timestamp while preserving other personal state."
      require_atomic? false

      change {Slink.Links.Changes.SetUserLinkTimestamp, attribute: :collected_at, mode: :clear}
    end

    update :unpin do
      description "Clears the owner's pin timestamp."
      require_atomic? false

      change {Slink.Links.Changes.SetUserLinkTimestamp, attribute: :pinned_at, mode: :clear}
    end
  end

  policies do
    policy action_type(:read) do
      authorize_if expr(user_id == ^actor(:id))
      authorize_if Slink.Admins.Checks.AdminCheck
    end

    policy action([:collect, :pin]) do
      authorize_if actor_present()
    end

    policy action([:update_user_link, :mark_collected, :mark_pinned, :uncollect, :unpin]) do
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
      allow_nil? true
      public? true

      description "When the link was most recently collected; repeated collection refreshes it, and nil means it is not collected."
    end

    attribute :pinned_at, :utc_datetime_usec do
      allow_nil? true
      public? true
      description "When the user pinned the link; nil means it is not pinned."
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

  Re-collecting refreshes `collected_at` so the link moves to the top of the
  collected feed, while keeping its existing title and note. `:title` and
  `:personal_note` are only stored when the collection row is first created.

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

    with {:ok, user_link} <-
           __MODULE__
           |> Ash.Changeset.for_create(:collect, params, actor: actor)
           |> Ash.create(domain: Slink.Links, actor: actor) do
      update_state(user_link, actor, :mark_collected)
    end
  end

  @doc """
  Pins `link_id` for `actor`, creating a personal relationship row when needed.
  """
  @spec pin(Slink.Accounts.User.t(), Ecto.UUID.t()) :: {:ok, t()} | {:error, term()}
  def pin(actor, link_id) do
    with {:ok, user_link} <-
           __MODULE__
           |> Ash.Changeset.for_create(:pin, %{link_id: link_id}, actor: actor)
           |> Ash.create(domain: Slink.Links, actor: actor) do
      ensure_timestamp(user_link, actor, :pinned_at, :mark_pinned)
    end
  end

  @doc """
  Clears `actor`'s pin for `link_id`. It is idempotent.
  """
  @spec unpin(Slink.Accounts.User.t(), Ecto.UUID.t()) :: :ok | {:error, term()}
  def unpin(actor, link_id) do
    with {:ok, user_link} <- fetch(actor, link_id) do
      case user_link do
        %__MODULE__{pinned_at: nil} ->
          :ok

        %__MODULE__{} = user_link ->
          case update_state(user_link, actor, :unpin) do
            {:ok, _updated} -> :ok
            {:error, error} -> {:error, error}
          end

        nil ->
          :ok
      end
    end
  end

  @doc """
  Returns the personal relationship row for `actor` and `link_id`, if one exists.
  """
  @spec fetch(Slink.Accounts.User.t(), Ecto.UUID.t()) :: {:ok, t() | nil} | {:error, term()}
  def fetch(actor, link_id) do
    __MODULE__
    |> Ash.Query.filter(link_id == ^link_id and user_id == ^actor.id)
    |> Ash.read_one(domain: Slink.Links, authorize?: false)
  end

  @doc "Returns whether `actor` has collected `link_id`."
  @spec collected?(Slink.Accounts.User.t(), Ecto.UUID.t()) :: boolean()
  def collected?(actor, link_id) do
    case fetch(actor, link_id) do
      {:ok, %__MODULE__{collected_at: %DateTime{}}} -> true
      _ -> false
    end
  end

  defp ensure_timestamp(user_link, actor, attribute, action) do
    if Map.get(user_link, attribute) do
      {:ok, user_link}
    else
      update_state(user_link, actor, action)
    end
  end

  defp update_state(user_link, actor, action) do
    user_link
    |> Ash.Changeset.for_update(action, %{}, actor: actor)
    |> Ash.update(domain: Slink.Links, actor: actor, authorize?: true)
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
