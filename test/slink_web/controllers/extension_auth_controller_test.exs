defmodule SlinkWeb.ExtensionAuthControllerTest do
  use SlinkWeb.ConnCase, async: false

  import Plug.Conn

  alias Slink.Accounts.Authx

  @stub SlinkWeb.ExtensionInfoAuthxStub
  @cache_key {Authx, :client, :browser_extension}

  setup do
    authx_config = Application.fetch_env!(:slink, :authx)
    :persistent_term.erase(@cache_key)

    Application.put_env(
      :slink,
      :authx,
      Keyword.put(authx_config, :req_options, plug: {Req.Test, @stub})
    )

    on_exit(fn ->
      Application.put_env(:slink, :authx, authx_config)
      :persistent_term.erase(@cache_key)
    end)

    :ok
  end

  describe "GET /api/extension/info" do
    test "returns this instance's authx extension configuration", %{conn: conn} do
      Req.Test.stub(@stub, fn conn ->
        assert conn.request_path ==
                 "/api/v1/clients/by-name/#{URI.encode(extension_client_name())}"

        Req.Test.json(conn, client_response("extension-client-id"))
      end)

      body = conn |> get(~p"/api/extension/info") |> json_response(200)

      assert %{
               "schema_version" => 1,
               "auth" => %{
                 "kind" => "authx_oidc",
                 "issuer" => issuer,
                 "authorization_endpoint" => authorization_endpoint,
                 "client_id" => "extension-client-id",
                 "scopes" => ["openid", "email"]
               }
             } = body

      assert issuer == Authx.base_url()
      assert authorization_endpoint == Authx.base_url() <> "/oidc/authorize"
    end

    test "does not leak server credentials", %{conn: conn} do
      Req.Test.stub(@stub, fn conn ->
        Req.Test.json(conn, client_response("extension-client-id"))
      end)

      body = conn |> get(~p"/api/extension/info") |> json_response(200)

      developer_api_key =
        Keyword.fetch!(Application.fetch_env!(:slink, :authx), :developer_api_key)

      refute Map.has_key?(body, "developer_api_key")
      refute String.contains?(inspect(body), developer_api_key)
    end

    test "reports unconfigured when the authx client cannot be fetched", %{conn: conn} do
      Req.Test.stub(@stub, fn conn -> send_resp(conn, 500, "") end)

      assert %{"schema_version" => 1, "auth" => %{"kind" => "unconfigured"}} =
               conn |> get(~p"/api/extension/info") |> json_response(200)
    end

    test "sets a short public cache header", %{conn: conn} do
      Req.Test.stub(@stub, fn conn ->
        Req.Test.json(conn, client_response("extension-client-id"))
      end)

      conn = get(conn, ~p"/api/extension/info")

      assert get_resp_header(conn, "cache-control") == ["public, max-age=60"]
    end

    test "serves the client from cache after the first request" do
      Req.Test.expect(@stub, 1, fn conn ->
        Req.Test.json(conn, client_response("cached-client-id"))
      end)

      for _ <- 1..2 do
        assert %{"auth" => %{"client_id" => "cached-client-id"}} =
                 build_conn() |> get(~p"/api/extension/info") |> json_response(200)
      end
    end
  end

  defp extension_client_name do
    :slink
    |> Application.fetch_env!(:authx)
    |> Keyword.fetch!(:extension)
    |> Keyword.fetch!(:client_name)
  end

  defp client_response(client_id) do
    %{
      "data" => %{
        "id" => client_id,
        "attributes" => %{
          "client_name" => extension_client_name(),
          "redirect_uris" => ["https://example.chromiumapp.org/"]
        }
      }
    }
  end
end
