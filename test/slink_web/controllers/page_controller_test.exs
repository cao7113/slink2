defmodule SlinkWeb.PageControllerTest do
  use SlinkWeb.ConnCase

  test "GET / shows the landing page and sign-in entry point", %{conn: conn} do
    response = conn |> get(~p"/") |> html_response(200)

    assert response =~ "Save the good"
    assert response =~ "YOUR LINKS, KEPT CLOSE"
    assert response =~ ~s(id="how-it-works")
    assert response =~ ~s(id="home-sign-in-link")
    assert response =~ ~s(href="/auth/user/authx")
    assert response =~ ~s(id="sign-in-link")
    refute response =~ ~s(id="dev-tools")
    refute response =~ ~s(id="user-tools")
    refute response =~ ~s(id="admin-tools")
  end

  test "GET / shows the signed-in user menu", %{conn: conn} do
    user = Slink.AccountsFixtures.user_fixture("reader@example.com")

    response =
      conn
      |> init_test_session(%{})
      |> AshAuthentication.Plug.Helpers.store_in_session(user)
      |> get(~p"/")
      |> html_response(200)

    assert response =~ ~s(id="current-user-email")
    assert response =~ "reader@example.com"
    assert response =~ ~s(id="user-tools")
    assert response =~ ~s(id="user-tools-toggle")
    assert response =~ ~s(id="user-tools-menu")
    assert response =~ ~s(id="oidc-authorization-link")
    assert response =~ ~s(id="sign-out-link")
    assert response =~ "Welcome back"
    refute response =~ ~s(id="sign-in-link")
  end
end
