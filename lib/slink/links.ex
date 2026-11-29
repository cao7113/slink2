defmodule Slink.Links do
  @moduledoc """
  Domain for shared links and personal collections.

  A `Slink.Links.Link` is the single public record for a URL. Authenticated
  users collect public links through `Slink.Links.UserLink`, which also holds
  the collector's private title override and note. Public tags and derived sites
  live here too.

  Cross-resource use cases live in `Slink.Links.Commands`, and this module is
  their public facade.
  """

  use Ash.Domain, otp_app: :slink, extensions: [AshAdmin.Domain, AshJsonApi.Domain]

  admin do
    show? true
  end

  resources do
    resource Slink.Links.Link
    resource Slink.Links.LinkTag
    resource Slink.Links.Site
    resource Slink.Links.Tag
    resource Slink.Links.UserLink
  end

  alias Slink.Links.Link
  alias Slink.Links.UserLink
  require Ash.Query

  @doc """
  Submits a new link with the given attributes on behalf of `actor`.
  Delegates to `Link`'s `:submit` action.
  """
  @spec submit_link(Slink.Accounts.User.t(), map()) :: {:ok, Link.t()} | {:error, term()}
  def submit_link(actor, attrs) do
    Link
    |> Ash.Changeset.for_create(:submit, attrs, actor: actor)
    |> Ash.create(domain: __MODULE__, actor: actor)
  end

  @doc """
  Looks up a link by its normalized `url_key`.
  """
  @spec get_link_by_url_key(String.t()) :: {:ok, Link.t() | nil} | {:error, term()}
  def get_link_by_url_key(key) do
    Link
    |> Ash.Query.filter(url_key == ^key)
    |> Ash.read_one(domain: __MODULE__, authorize?: false)
  end

  @doc """
  Fetches a user link for `actor` and `link_id`.
  """
  @spec get_user_link(Slink.Accounts.User.t(), Ecto.UUID.t()) ::
          {:ok, UserLink.t() | nil} | {:error, term()}
  def get_user_link(actor, link_id) do
    UserLink.fetch(actor, link_id)
  end

  @doc """
  Collects an existing link for `actor` by its `link_id`.
  Delegates to `Slink.Links.UserLink.collect/3`.
  """
  @spec collect_link(Slink.Accounts.User.t(), Ecto.UUID.t(), keyword()) ::
          {:ok, UserLink.t()} | {:error, term()}
  def collect_link(actor, link_id, opts \\ []) do
    UserLink.collect(actor, link_id, opts)
  end

  @doc """
  Removes `actor`'s collection for `link_or_user_link_id`.
  Accepts either a `link_id` or a `user_link_id`. It is idempotent:
  returns `:ok` even if the collection does not exist.
  """
  @spec uncollect(Slink.Accounts.User.t(), Ecto.UUID.t()) :: :ok | {:error, term()}
  def uncollect(actor, target_id) do
    # Try finding UserLink by user_link_id first, then fallback to link_id
    query =
      UserLink
      |> Ash.Query.filter(user_id == ^actor.id and (id == ^target_id or link_id == ^target_id))

    case Ash.read_one(query, domain: __MODULE__, authorize?: false) do
      {:ok, %UserLink{} = user_link} ->
        Ash.destroy(user_link,
          action: :uncollect,
          domain: __MODULE__,
          actor: actor,
          authorize?: true
        )

      {:ok, nil} ->
        :ok

      {:error, error} ->
        {:error, error}
    end
  end

  @doc """
  Updates `actor`'s private title or personal note for `link_id`.
  """
  @spec update_personal(Slink.Accounts.User.t(), Ecto.UUID.t(), map() | keyword()) ::
          {:ok, UserLink.t()} | {:error, term()}
  def update_personal(actor, link_id, attrs) do
    with {:ok, user_link} <- UserLink.fetch(actor, link_id) do
      if user_link do
        user_link
        |> Ash.Changeset.for_update(:update_personal, attrs, actor: actor)
        |> Ash.update(domain: __MODULE__, actor: actor, authorize?: true)
      else
        {:error, :not_found}
      end
    end
  end

  @doc """
  Updates the shared title, description, or tags of `link_id`.
  Caller must be the submitter or an administrator.
  """
  @spec update_shared(Slink.Accounts.User.t(), Ecto.UUID.t(), map() | keyword(), keyword()) ::
          {:ok, Link.t()} | {:error, term()}
  def update_shared(actor, link_id, attrs, opts \\ []) do
    tag_names = Keyword.get(opts, :tag_names)

    with {:ok, link} <- Ash.get(Link, link_id, domain: __MODULE__, actor: actor, authorize?: true),
         {:ok, link} <- update_shared_attrs(link, attrs, actor),
         {:ok, link} <- maybe_set_tags(link, tag_names, actor) do
      {:ok, link}
    end
  end

  defp update_shared_attrs(link, attrs, _actor) when map_size(attrs) == 0, do: {:ok, link}

  defp update_shared_attrs(link, attrs, actor) do
    link
    |> Ash.Changeset.for_update(:update_shared, attrs, actor: actor)
    |> Ash.update(domain: __MODULE__, actor: actor, authorize?: true)
  end

  defp maybe_set_tags(link, nil, _actor), do: {:ok, link}

  defp maybe_set_tags(link, tag_names, actor) do
    link
    |> Ash.Changeset.for_update(:set_tags, %{tag_names: tag_names}, actor: actor)
    |> Ash.update(domain: __MODULE__, actor: actor, authorize?: true)
  end
end
