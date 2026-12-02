defmodule Slink.Ops do
  @moduledoc """
  Operational entry points for trusted IEx sessions and mix tasks.

  Emails identify a `Slink.Accounts.User`. Bootstrap grants administrator
  access without an actor, so it bypasses Ash policies: the only protection is
  the trust placed in operational shell access.

  Never call this module from the web application.
  """

  alias Slink.Accounts
  alias Slink.Accounts.User
  alias Slink.Admins

  @doc """
  Grants administrator access to the user identified by `user_ref`.

  Returns `{:ok, admin}` on success, or `{:error, reason}` on failure.
  """
  def bootstrap_admin(user_ref) when is_binary(user_ref) do
    with {:ok, %User{} = user} <- Accounts.fetch_user_by_ref(user_ref) do
      Admins.bootstrap_admin(user)
    else
      {:ok, nil} -> {:error, :user_not_found}
      error -> error
    end
  end

  def bootstrap_admin(_user_ref), do: {:error, :user_not_found}

  def bootstrap_master_admin do
    Admins.master_email()
    |> bootstrap_admin()
  end

  @doc """
  Grants link submission access to the user identified by `user_ref`.

  Records the grant time in `allow_submit_at`. Returns `{:ok, user}` or
  `{:error, reason}`.
  """
  def grant_submit_access(user_ref) when is_binary(user_ref) do
    update_submit_access(user_ref, :grant_submit_access)
  end

  def grant_submit_access(_user_ref), do: {:error, :user_not_found}

  @doc """
  Revokes link submission access by clearing `allow_submit_at`.
  """
  def revoke_submit_access(user_ref) when is_binary(user_ref) do
    update_submit_access(user_ref, :revoke_submit_access)
  end

  def revoke_submit_access(_user_ref), do: {:error, :user_not_found}

  ## Links

  @doc """
  Collects `url` for the user identified by `actor_ref`.

  This is the personal-collection entry point: it delegates to
  `Slink.Links.Commands.CollectUrl`, which submits the link first when the URL
  does not exist yet, then writes the user's collection.
  """
  def collect_url(actor_ref, url, opts \\ []) do
    with {:ok, %User{} = user} <- Accounts.fetch_user_by_ref(actor_ref) do
      Slink.Links.Commands.CollectUrl.run(user, url, opts)
    else
      {:ok, nil} -> {:error, :user_not_found}
      error -> error
    end
  end

  @doc """
  Submits `url` to the platform on behalf of the user identified by `actor_ref`.

  Goes through `Slink.Links.ensure_link_by_url/3`, so it is idempotent and shares
  all of its rules with `collect_url/3`: normalization, visibility, submission
  eligibility and the concurrent-insert race are decided there. It creates only
  the shared `Slink.Links.Link` and never writes a `UserLink`.

  Returns `{:ok, link, :created | :already_existed}`. Creating requires
  submission eligibility (`allow_submit_at`); finding an existing link does not.
  """
  def submit_url(actor_ref, url, attrs \\ %{}) do
    with {:ok, %User{} = user} <- Accounts.fetch_user_by_ref(actor_ref) do
      Slink.Links.ensure_link_by_url(user, url, attrs)
    else
      {:ok, nil} -> {:error, :user_not_found}
      error -> error
    end
  end

  defp update_submit_access(user_ref, action) do
    with {:ok, %User{} = user} <- Accounts.fetch_user_by_ref(user_ref) do
      user
      |> Ash.Changeset.for_update(action, %{})
      |> Ash.update(domain: Slink.Accounts, authorize?: false)
    else
      {:ok, nil} -> {:error, :user_not_found}
      error -> error
    end
  end
end
