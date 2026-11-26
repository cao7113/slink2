defmodule SlinkWeb.Auth.AdminActorPlug do
  # https://ash-admin.hexdocs.pm/getting-started-with-ash-admin.html#security
  @moduledoc false
  @behaviour AshAdmin.ActorPlug

  @doc false
  @impl true
  def actor_assigns(socket, session) do
    user = socket.assigns[:current_user]

    [
      actor: user,
      actor_domain: Slink.Accounts,
      actor_resources: [{Slink.Accounts, Slink.Accounts.User}],
      actor_paused: false,
      authorizing: false,
      actor_tenant: session["tenant"],
      tenant: session["tenant"],
      actor_controls?: true
    ]
  end

  @doc false
  @impl true
  def set_actor_session(conn), do: conn
end
