defmodule SlinkWeb.ExtensionAuthControllerTest do
  use SlinkWeb.ConnCase, async: false

  import Slink.AccountsFixtures

  require Ash.Query

  alias Slink.Accounts

  @redirect_uri "https://test-extension.chromiumapp.org/"
  @stub_result_key :extension_oidc_stub_result

  setup do
    previous_client = Application.get_env(:slink, :extension_oidc_client)
    previous_redirect_uris = Application.get_env(:slink, :extension_oidc_redirect_uris)

    Application.put_env(:slink, :extension_oidc_client, Slink.StubExtensionOidc)
    Application.put_env(:slink, :extension_oidc_redirect_uris, [@redirect_uri])

    on_exit(fn ->
      restore_env(:extension_oidc_client, previous_client)
      restore_env(:extension_oidc_redirect_uris, previous_redirect_uris)
      Application.delete_env(:slink, @stub_result_key)
    end)

    :ok
  end

  describe "POST /api/extension/authx" do
    test "issues an API key for a verified Authx identity", %{conn: conn} do
      stub_exchange({:ok, user_info(), %{"access_token" => "access-token"}})

      body = json_response(post_authx(conn), 200)

      assert String.starts_with?(body["token"], "slink_")
      assert is_binary(body["key_id"])
      assert body["user"]["email"] == "person@example.com"

      assert {:ok, expires_at, _offset} = DateTime.from_iso8601(body["expires_at"])
      assert DateTime.after?(expires_at, DateTime.utc_now())

      assert {:ok, %{email: email}} = Accounts.fetch_user_by_ref("person@example.com")
      assert to_string(email) == "person@example.com"
    end

    test "rejects requests with missing fields", %{conn: conn} do
      conn = post(conn, "/api/extension/authx", %{"code" => "short"})

      assert response(conn, 400) == "Invalid extension authorization request"
    end

    test "rejects a redirect URI that is not allowlisted", %{conn: conn} do
      conn = post_authx(conn, %{"redirect_uri" => "https://evil.example.com/"})

      assert response(conn, 400) == "Invalid extension authorization request"
    end

    test "rejects an invalid or expired authorization code", %{conn: conn} do
      stub_exchange({:error, :invalid_code})

      assert response(post_authx(conn), 401) == "Invalid or expired authorization code"
    end

    test "rejects an Authx account with an unverified email", %{conn: conn} do
      info = Map.put(user_info(), "email_verified", false)
      stub_exchange({:ok, info, %{"access_token" => "access-token"}})

      assert response(post_authx(conn), 401) == "Authx account email is not verified"
    end
  end

  describe "GET /api/extension/me" do
    test "returns the user for a valid API key", %{conn: conn} do
      user = user_fixture("me@example.com")
      {token, _api_key} = api_key_fixture(user)

      conn =
        conn
        |> put_req_header("authorization", "Bearer #{token}")
        |> get("/api/extension/me")

      assert json_response(conn, 200) == %{"id" => user.id, "email" => "me@example.com"}
    end

    test "rejects requests without an API key", %{conn: conn} do
      conn = get(conn, "/api/extension/me")

      assert response(conn, 401) == "Authentication required"
    end
  end

  describe "DELETE /api/extension/session" do
    test "revokes the caller's API key", %{conn: conn} do
      user = user_fixture("revoke@example.com")
      {token, api_key} = api_key_fixture(user)

      conn =
        conn
        |> put_req_header("authorization", "Bearer #{token}")
        |> delete("/api/extension/session", %{"key_id" => api_key.id})

      assert response(conn, 204) == ""

      assert {:ok, []} =
               Accounts.ApiKey
               |> Ash.Query.filter(id == ^api_key.id)
               |> Ash.read(domain: Accounts, authorize?: false)
    end

    test "does not revoke another user's API key", %{conn: conn} do
      user = user_fixture("owner@example.com")
      {token, _api_key} = api_key_fixture(user)

      other_user = user_fixture("other@example.com")
      {_other_token, other_key} = api_key_fixture(other_user)

      conn =
        conn
        |> put_req_header("authorization", "Bearer #{token}")
        |> delete("/api/extension/session", %{"key_id" => other_key.id})

      assert response(conn, 204) == ""

      assert {:ok, %Accounts.ApiKey{}} =
               Ash.get(Accounts.ApiKey, other_key.id, domain: Accounts, authorize?: false)
    end
  end

  defp post_authx(conn, overrides \\ %{}) do
    params =
      Map.merge(
        %{
          "code" => "authorization-code",
          "state" => String.duplicate("s", 32),
          "nonce" => String.duplicate("n", 32),
          "code_verifier" => String.duplicate("v", 64),
          "redirect_uri" => @redirect_uri
        },
        overrides
      )

    post(conn, "/api/extension/authx", params)
  end

  defp user_info do
    %{
      "sub" => "authx-sub-#{System.unique_integer([:positive])}",
      "email" => "person@example.com",
      "email_verified" => true
    }
  end

  defp stub_exchange(result) do
    Application.put_env(:slink, @stub_result_key, result)
  end

  defp restore_env(key, nil), do: Application.delete_env(:slink, key)
  defp restore_env(key, value), do: Application.put_env(:slink, key, value)
end
