defmodule SlinkWeb.AdminDashboardTest do
  use SlinkWeb.ConnCase, async: false

  import Phoenix.LiveViewTest

  alias Slink.Admins

  test "administrator access is managed through Ash Admin, not a dedicated page" do
    assert :error =
             Phoenix.Router.route_info(SlinkWeb.Router, "GET", "/manage/users", "localhost")
  end

  test "dashboard routes and navigation require a current administrator", %{conn: conn} do
    admin = create_user("dashboard-admin@example.com")
    member = create_user("dashboard-member@example.com")
    assert {:ok, _} = Admins.bootstrap_admin(admin)

    assert redirected_to(get(conn, "/admin")) == "/"
    assert redirected_to(get(signed_in_conn(member), "/admin")) == "/"
    assert {:ok, _view, _html} = live(signed_in_conn(admin), "/admin")

    guest_html = html_response(get(conn, "/"), 200)
    member_html = html_response(get(signed_in_conn(member), "/"), 200)
    refute guest_html =~ ~s(id="admin-tools")
    refute member_html =~ ~s(id="admin-tools")

    html = html_response(get(signed_in_conn(admin), "/"), 200)
    assert html =~ ~s(id="admin-tools")
    assert html =~ ~s(id="admin-tools-toggle")
    assert html =~ ~s(id="admin-tools-menu")
    assert html =~ ~s(id="admin-dashboard-link")
    assert html =~ ~s(href="/admin")
    assert html =~ ~s(id="current-user-admin")
    assert html =~ "(admin)"
  end

  defp create_user(email), do: Slink.AccountsFixtures.user_fixture(email)

  defp signed_in_conn(user), do: Slink.AccountsFixtures.signed_in_conn(user)
end
