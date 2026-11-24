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
end
