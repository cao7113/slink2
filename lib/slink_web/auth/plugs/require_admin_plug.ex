defmodule SlinkWeb.Auth.RequireAdminPlug do
  @moduledoc """
  Redirects non-administrators away from administrator-only routes.
  """

  import Plug.Conn
  import Phoenix.Controller, only: [redirect: 2]

  def init(opts), do: opts

  def call(conn, _opts) do
    user = conn.assigns[:current_user]

    if user && Slink.Admins.admin?(user) do
      conn
    else
      conn |> redirect(to: "/") |> halt()
    end
  end
end
