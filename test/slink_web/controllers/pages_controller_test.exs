defmodule SlinkWeb.PagesControllerTest do
  use SlinkWeb.ConnCase

  test "/pages redirects to the landing page", %{conn: conn} do
    conn = get(conn, ~p"/pages")

    assert redirected_to(conn) == ~p"/pages/landing"
  end

  test "landing keeps the product story and links to the extension", %{conn: conn} do
    response = conn |> get(~p"/pages/landing") |> html_response(200)

    assert response =~ "Collect the good"
    assert response =~ ~s(id="landing-extension-link")
    assert response =~ ~s(href="/pages/extension")
    assert response =~ ~s(id="landing-sign-in-link")
    assert response =~ ~s(id="sign-in-link")
  end

  test "landing shows the signed-in entry point", %{conn: conn} do
    user = Slink.AccountsFixtures.user_fixture("landing-reader@example.com")

    response =
      conn
      |> init_test_session(%{})
      |> AshAuthentication.Plug.Helpers.store_in_session(user)
      |> get(~p"/pages/landing")
      |> html_response(200)

    assert response =~ ~s(id="signed-in-welcome")
    assert response =~ ~s(id="current-user-email")
    refute response =~ ~s(id="landing-sign-in-link")
  end

  test "extension page covers installation and the shortcut", %{conn: conn} do
    response = conn |> get(~p"/pages/extension") |> html_response(200)

    assert response =~ ~s(id="extension-install-store")
    assert response =~ ~s(id="extension-install-dev")
    assert response =~ ~s(id="extension-shortcut")
    assert response =~ "chrome://extensions/shortcuts"
    assert response =~ ~s(id="nav-extension-link")
    refute response =~ ~s(id="dev-tools")
    refute response =~ ~s(id="user-tools")
  end
end
