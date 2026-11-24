defmodule SlinkWeb.AuthControllerTest do
  use SlinkWeb.ConnCase

  test "stores a safe return path and sends the user to sign-in", %{conn: conn} do
    conn = get(conn, ~p"/auth/sign-in-with-return?return_to=/links/123")

    assert redirected_to(conn) == ~p"/sign-in"
    assert get_session(conn, :return_to) == "/links/123"
  end

  test "ignores an external return path", %{conn: conn} do
    conn = get(conn, ~p"/auth/sign-in-with-return?return_to=https://example.com")

    assert redirected_to(conn) == ~p"/sign-in"
    assert get_session(conn, :return_to) == "/"
  end
end
