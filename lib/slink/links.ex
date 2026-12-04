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
  alias Slink.Links.Url
  alias Slink.Links.UserLink
  require Ash.Query

  @typedoc """
  A `Link` record or its id.
  """
  @type link_ref :: Link.t() | Ecto.UUID.t()

  @doc """
  Creates a link from `url` on behalf of `actor`.

  This is the low-level create step: it does **not** look up an existing link,
  so submitting a URL that is already taken fails. Use `ensure_link_by_url/3`
  from entry points - it adds the lookup, visibility and concurrency handling
  that "did I already save this?" actually needs.

  Accepts a raw URL or an already parsed `Slink.Links.Url`. When parsed, the
  value is handed to the `:submit` action through its private `:parsed_url`
  argument, so `PrepareUrl` does not normalize it a second time.

  `params` may contain `:title`, `:desc`, `:visibility` and `:tag_names`;
  anything else is dropped before reaching the action.
  """
  @spec submit_link(Slink.Accounts.User.t(), Url.url_ref(), map()) ::
          {:ok, Link.t()} | {:error, term()}
  def submit_link(actor, url, params \\ %{}) do
    with {:ok, parsed} <- Url.parse_for_changeset(url) do
      Link
      |> Ash.Changeset.new()
      |> Ash.Changeset.set_argument(:parsed_url, parsed)
      |> Ash.Changeset.for_create(:submit, Url.to_link_attrs(parsed, params), actor: actor)
      |> Ash.create(domain: __MODULE__, actor: actor)
    end
  end

  @doc """
  Ensures that `url` has a `Link` and returns it with what happened.

  This is the single "URL → Link" primitive. Every URL-based entry point
  (collect, submit, CLI, imports, the planned conflict submission) goes through
  it, so normalization, visibility, eligibility and the insert race are decided
  in exactly one place instead of being re-derived per entry point.

    * accepts a raw URL or an already parsed `Slink.Links.Url`; parsing is
      idempotent, and the same key drives both the lookup and the insert;
    * the lookup goes through the read policies, so a link the actor may not see
      (another user's private link) is indistinguishable from a missing one;
    * a missing link is submitted on behalf of `actor`, which requires
      submission eligibility (`allow_submit_at`). Finding an existing link needs
      no eligibility, because nothing is being submitted;
    * when the insert loses a race against a concurrent request, the winning row
      is reused instead of surfacing a unique-constraint error.

  Returns `{:ok, link, :created}` when this call created the link,
  `{:ok, link, :already_existed}` when the link was already there, and
  `{:error, reason}` otherwise. A URL taken by a link the actor may not see
  produces the same "is not available" error as collecting a link that does not
  exist: the other row is never revealed.
  """
  @spec ensure_link_by_url(Slink.Accounts.User.t() | nil, Url.url_ref(), map()) ::
          {:ok, Link.t(), :created | :already_existed} | {:error, term()}
  def ensure_link_by_url(actor, url, params \\ %{}) do
    with {:ok, parsed} <- Url.parse_for_changeset(url),
         {:ok, existing} <- find_visible_link_by_key(actor, parsed.key) do
      case existing do
        %Link{} = link ->
          {:ok, link, :already_existed}

        nil ->
          case submit_link(actor, parsed, params) do
            {:ok, link} -> {:ok, link, :created}
            {:error, error} -> reuse_after_failed_insert(actor, parsed.key, error)
          end
      end
    end
  end

  @doc """
  Finds the `Link` for `url` when `actor` is allowed to see it.

  Takes a raw URL or an already parsed `Slink.Links.Url` and applies the read
  policies, so the answer is what the actor may see rather than what exists:
  another user's private link comes back as `nil`, exactly like a URL that was
  never submitted. Guests (`actor: nil`) can look up public links.

  Use it for read-only checks ("is this page already on the platform?"); use
  `ensure_link_by_url/3` when a missing link should be created.
  """
  @spec find_link_by_url(Slink.Accounts.User.t() | nil, Url.url_ref()) ::
          {:ok, Link.t() | nil} | {:error, term()}
  def find_link_by_url(actor, url) do
    with {:ok, parsed} <- Url.parse_for_changeset(url) do
      find_visible_link_by_key(actor, parsed.key)
    end
  end

  def find_link_by_url(url), do: find_link_by_url(nil, url)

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
  Pins an existing link for `actor`.
  """
  @spec pin_link(Slink.Accounts.User.t(), Ecto.UUID.t()) ::
          {:ok, UserLink.t()} | {:error, term()}
  def pin_link(actor, link_id) do
    UserLink.pin(actor, link_id)
  end

  @doc """
  Clears `actor`'s pin for `link_id`. It is idempotent.
  """
  @spec unpin_link(Slink.Accounts.User.t(), Ecto.UUID.t()) :: :ok | {:error, term()}
  def unpin_link(actor, link_id) do
    UserLink.unpin(actor, link_id)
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
  Clears `actor`'s collection timestamp for `link_or_user_link_id`.
  Accepts either a `link_id` or a `user_link_id`. It preserves pin and personal
  fields and is idempotent.
  """
  @spec uncollect(Slink.Accounts.User.t(), Ecto.UUID.t()) :: :ok | {:error, term()}
  def uncollect(actor, target_id) do
    # Try finding UserLink by user_link_id first, then fallback to link_id
    query =
      UserLink
      |> Ash.Query.filter(user_id == ^actor.id and (id == ^target_id or link_id == ^target_id))

    case Ash.read_one(query, domain: __MODULE__, authorize?: false) do
      {:ok, %UserLink{} = user_link} ->
        case user_link
             |> Ash.Changeset.for_update(:uncollect, %{}, actor: actor)
             |> Ash.update(domain: __MODULE__, actor: actor, authorize?: true) do
          {:ok, _user_link} -> :ok
          {:error, error} -> {:error, error}
        end

      {:ok, nil} ->
        :ok

      {:error, error} ->
        {:error, error}
    end
  end

  @doc """
  Updates `actor`'s `UserLink` for `link_id`: the private title override and
  personal note.

  Counterpart of `get_user_link/2`; the caller must own the collection.
  """
  @spec update_user_link(Slink.Accounts.User.t(), Ecto.UUID.t(), map() | keyword()) ::
          {:ok, UserLink.t()} | {:error, term()}
  def update_user_link(actor, link_id, attrs) do
    with {:ok, user_link} <- UserLink.fetch(actor, link_id) do
      if user_link do
        user_link
        |> Ash.Changeset.for_update(:update_user_link, attrs, actor: actor)
        |> Ash.update(domain: __MODULE__, actor: actor, authorize?: true)
      else
        {:error, :not_found}
      end
    end
  end

  @doc """
  Updates the shared `Link` for `link_ref`: title and description, plus its tags
  when `attrs` contains `:tag_names`. Caller must be the submitter or an
  administrator.
  """
  @spec update_link(Slink.Accounts.User.t(), link_ref(), map() | keyword()) ::
          {:ok, Link.t()} | {:error, term()}
  def update_link(actor, link_ref, attrs) do
    with {:ok, link} <- fetch_link(actor, link_ref) do
      link
      |> Ash.Changeset.for_update(:update_link, attrs, actor: actor)
      |> Ash.update(domain: __MODULE__, actor: actor, authorize?: true)
    end
  end

  @doc """
  Hard-deletes `link_ref` on behalf of `actor`.

  The submitter may delete a link only when nobody else has collected it;
  administrators may delete any link. The resource action enforces both rules.
  """
  @spec delete_link(Slink.Accounts.User.t(), link_ref()) :: :ok | {:error, term()}
  def delete_link(actor, link_ref) do
    with {:ok, link} <- fetch_link(actor, link_ref) do
      link
      |> Ash.Changeset.for_destroy(:delete, %{}, actor: actor)
      |> Ash.destroy(domain: __MODULE__, actor: actor, authorize?: true)
    end
  end

  # A struct the caller already holds needs no read; the update action's policies
  # still check submitter/administrator access.
  defp fetch_link(_actor, %Link{} = link), do: {:ok, link}

  defp fetch_link(actor, link_id) do
    Ash.get(Link, link_id, domain: __MODULE__, actor: actor, authorize?: true)
  end

  # The primary lookup runs through the policies: rows the actor may not read are
  # reported as `nil`, so callers never have to ask whether a row exists. The
  # admin check cannot be expressed as a filter, so Ash refuses the whole query
  # instead of filtering rows out; that refusal means the same thing here.
  defp find_visible_link_by_key(actor, key) do
    Link
    |> Ash.Query.filter(url_key == ^key)
    |> Ash.read_one(domain: __MODULE__, actor: actor)
    |> case do
      {:ok, link} -> {:ok, link}
      {:error, %Ash.Error.Forbidden{}} -> {:ok, nil}
      {:error, error} -> {:error, error}
    end
  end

  # Deliberately unchecked, and only used to explain a failed insert: at that
  # point the caller already knows the URL is taken and must not learn more than
  # "taken" from it.
  defp find_link_by_key(key) do
    Link
    |> Ash.Query.filter(url_key == ^key)
    |> Ash.read_one(domain: __MODULE__, authorize?: false)
  end

  # The lookup found nothing, so a failed insert is almost always a concurrent
  # request that created the same URL first: re-read and reuse that row.
  #
  # If the URL turns out to be held by a link this actor may not see (another
  # user's private link), answer exactly like a missing link - the "not
  # available" error - rather than leaking that the row exists. This is the
  # branch where the planned conflict submission (docs/links-model.md, D2) will
  # hook in; any other insert failure is returned unchanged.
  defp reuse_after_failed_insert(actor, key, error) do
    case find_link_by_key(key) do
      {:ok, %Link{} = link} ->
        if Ash.can?({link, :read}, actor) do
          {:ok, link, :already_existed}
        else
          {:error, unavailable_error()}
        end

      {:ok, nil} ->
        {:error, error}

      {:error, lookup_error} ->
        {:error, lookup_error}
    end
  end

  defp unavailable_error do
    Ash.Error.Changes.InvalidAttribute.exception(field: :url, message: "is not available")
  end
end
