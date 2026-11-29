defmodule SlinkWeb.PageController do
  use SlinkWeb, :controller

  def pages(conn, _params) do
    redirect(conn, to: ~p"/pages/landing")
  end

  def landing(conn, _params) do
    render(conn, :landing,
      current_user: conn.assigns[:current_user],
      page_title: "Why Slink"
    )
  end

  def extension(conn, _params) do
    render(conn, :extension,
      current_user: conn.assigns[:current_user],
      page_title: "Slink Collector"
    )
  end
end
