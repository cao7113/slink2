defmodule Slink.Accounts.Authx do
  @moduledoc """
  Authx adapter for oidc clients and token exchange.
  """

  alias SlinkWeb.Endpoint, as: Endpoint
  require Logger

  ## Config

  def config do
    # read from table? dynamic config to support multiple environments?
    Application.fetch_env!(:slink, :authx)
  end

  def my_apps_url do
    "#{base_url()}/settings/apps"
  end

  defp base_url do
    Keyword.fetch!(config(), :base_url)
  end

  def redirect_callback_url do
    Endpoint.url() <> "/auth/user/authx/callback"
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

    case Req.get(url, headers: headers()) do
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

    case Req.post(url, headers: headers(), body: Jason.encode!(payload)) do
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

  defp extract_client(%{"data" => %{"id" => id, "attributes" => attrs}}) do
    Map.put(attrs, "client_id", id)
  end

  defp extract_client(body), do: body
end
