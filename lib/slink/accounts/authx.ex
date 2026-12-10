defmodule Slink.Accounts.Authx do
  @moduledoc """
  Authx adapter for oidc clients and token exchange.
  """

  alias SlinkWeb.Endpoint, as: Endpoint
  require Logger

  @extension_scopes ["openid", "email"]

  # Keep config requests short so the extension gets a fast, clear failure when
  # Authx is down instead of hanging the login flow.
  @http_options [
    receive_timeout: 5_000,
    connect_options: [timeout: 2_000],
    retry: false
  ]

  ## Config

  def config do
    # read from table? dynamic config to support multiple environments?
    Application.fetch_env!(:slink, :authx)
  end

  def my_apps_url do
    "#{base_url()}/settings/apps"
  end

  def base_url do
    Keyword.fetch!(config(), :base_url)
  end

  def redirect_callback_url do
    Endpoint.url() <> "/auth/user/authx/callback"
  end

  ## Browser Extension

  @doc """
  Describes how this service instance expects the browser extension to log in.

  The extension only knows the Slink2 origin; everything else (issuer,
  authorization endpoint, public client id, scopes) is served from here, so a
  re-registered Authx client does not require a new extension build.

  Returns `auth.kind: "authx_oidc"` when the extension client is available and
  `"unconfigured"` when it is not. The latter is a configuration state, not an
  error: the service is reachable but login is not enabled yet.
  """
  def extension_info do
    case ensure_client_with_cache(:browser_extension) do
      {:ok, %{"client_id" => client_id}} when is_binary(client_id) ->
        %{
          "schema_version" => 1,
          "auth" => %{
            "kind" => "authx_oidc",
            "issuer" => base_url(),
            "authorization_endpoint" => base_url() <> "/oidc/authorize",
            "client_id" => client_id,
            "scopes" => @extension_scopes
          }
        }

      {:error, reason} ->
        Logger.warning("Authx extension info unavailable: #{inspect(reason)}")
        unconfigured_extension_info()

      {:ok, client} ->
        Logger.warning("Authx extension client has no client_id: #{inspect(client)}")
        unconfigured_extension_info()
    end
  end

  defp unconfigured_extension_info do
    %{"schema_version" => 1, "auth" => %{"kind" => "unconfigured"}}
  end

  @doc """
  Exchanges a browser-extension authorization code with Authx.

  The extension performs the authorization request itself (public client +
  PKCE). This module runs on the server so that the token exchange and ID Token
  verification do not depend on the extension implementing JWT validation.

  Exchanges `code` for Authx tokens and returns the verified user claims.

  `state`, `nonce` and `verifier` come from the extension's authorization
  request and are checked by Assent against the provider response.
  """
  @spec exchange_extension_info(String.t(), String.t(), String.t(), String.t(), String.t()) ::
          {:ok, map(), map()} | {:error, :invalid_code}
  def exchange_extension_info(code, state, nonce, verifier, redirect_uri)
      when is_binary(code) and is_binary(state) and is_binary(nonce) and
             is_binary(verifier) and is_binary(redirect_uri) do
    client = get_browser_client!()

    config = [
      client_id: client["client_id"],
      base_url: base_url(),
      redirect_uri: redirect_uri,
      client_authentication_method: "none",
      code_verifier: true,
      # http_adapter:
      #   Application.get_env(
      #     :ash_authentication,
      #     :http_adapter,
      #     {Assent.HTTPAdapter.Finch, supervisor: AshAuthentication.Finch}
      #   ),
      session_params: %{state: state, nonce: nonce, code_verifier: verifier}
    ]

    case Assent.Strategy.OIDC.callback(config, %{"code" => code, "state" => state}) do
      {:ok, %{user: user_info, token: oauth_tokens}} ->
        {:ok, user_info, oauth_tokens}

      {:error, reason} ->
        Logger.warning("Authx extension token exchange failed: #{inspect(reason)}")
        {:error, :invalid_code}
    end
  end

  def get_browser_client! do
    with {:ok, client} <- ensure_client_with_cache(:browser_extension) do
      client
    else
      err ->
        raise "Failed to get authx client: #{inspect(err)}"
    end
  end

  ## Clients API

  def ensure_client_with_cache(name \\ :web, force \\ false) do
    key = {__MODULE__, :client, name}

    if force do
      :persistent_term.erase(key)
    end

    case :persistent_term.get(key, nil) do
      nil ->
        with {:ok, client} <- ensure_client(name) do
          cached_client = client |> Map.put("cached_at", DateTime.utc_now())
          :ok = :persistent_term.put(key, cached_client)
          Logger.info("Cached authx client for #{name}: #{inspect(cached_client)}")
          {:ok, cached_client}
        end

      client ->
        {:ok, client}
    end
  end

  def ensure_client(name \\ :web)

  def ensure_client(:web) do
    client_name = Keyword.fetch!(config(), :client_name)
    ensure_client(client_name, redirect_callback_url())
  end

  def ensure_client(:browser_extension) do
    extension_config = Keyword.fetch!(config(), :extension)
    client_name = Keyword.fetch!(extension_config, :client_name)
    redirect_uris = Keyword.fetch!(extension_config, :redirect_uris)
    ensure_client(client_name, redirect_uris)
  end

  def ensure_client(client_name, redirect_uris, opts \\ []) when is_binary(client_name) do
    case fetch_client(client_name) do
      {:ok, nil} -> register_client(client_name, redirect_uris, opts)
      {:ok, client} -> {:ok, client}
      {:error, reason} -> {:error, reason}
    end
  end

  def fetch_client(client_name) when is_binary(client_name) do
    url = "#{base_url()}/api/v1/clients/by-name/#{URI.encode(client_name)}"

    case Req.get(url, request_options(headers: headers())) do
      {:ok, %{status: 200, body: body}} ->
        {:ok, extract_client(body)}

      {:ok, %{status: 404}} ->
        {:ok, nil}

      {:ok, %{status: status, body: body}} ->
        {:error, {:unexpected_status, status, body}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  def register_client(client_name, redirect_uris, opts \\ []) when is_binary(client_name) do
    url = "#{base_url()}/api/v1/clients"

    payload = %{
      data: %{
        type: "client",
        attributes: %{
          client_name: client_name,
          redirect_uris: List.wrap(redirect_uris),
          grant_types: Keyword.get(opts, :grant_types, ["authorization_code"]),
          response_types: Keyword.get(opts, :response_types, ["code"]),
          token_endpoint_auth_method: Keyword.get(opts, :token_endpoint_auth_method, "none"),
          scope: Keyword.get(opts, :scope, "openid email profile")
        }
      }
    }

    case Req.post(url, request_options(headers: headers(), body: Jason.encode!(payload))) do
      {:ok, %{status: status, body: body}} when status in [200, 201] ->
        {:ok, extract_client(body)}

      {:ok, %{status: status, body: body}} ->
        {:error, {:unexpected_status, status, body}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp headers do
    developer_api_key = Keyword.fetch!(config(), :developer_api_key)

    [
      {"authorization", "Bearer #{developer_api_key}"},
      {"content-type", "application/vnd.api+json"},
      {"accept", "application/vnd.api+json"}
    ]
  end

  # `:authx` may carry `req_options` (for example a `Req.Test` plug in tests).
  defp request_options(opts) do
    extra =
      case Application.get_env(:slink, :authx) do
        config when is_list(config) -> Keyword.get(config, :req_options, [])
        _ -> []
      end

    Keyword.merge(@http_options ++ opts, extra)
  end

  defp extract_client(%{"data" => %{"id" => id, "attributes" => attrs}}) do
    Map.put(attrs, "client_id", id)
  end

  defp extract_client(body), do: body
end
