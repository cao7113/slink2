defmodule Slink.Secrets do
  use AshAuthentication.Secret
  alias Slink.Accounts.Authx

  require Logger

  def secret_for(
        [:authentication, :tokens, :signing_secret],
        Slink.Accounts.User,
        _opts,
        _context
      ) do
    Application.fetch_env(:slink, :token_signing_secret)
  end

  def secret_for(
        [:authentication, :strategies, :authx, key] = path,
        Slink.Accounts.User,
        _opts,
        _context
      )
      when key in [:client_id, :base_url, :redirect_uri] do
    with {:ok, config} <- Authx.ensure_client_with_cache() do
      val =
        case key do
          :base_url ->
            Authx.config()[:base_url]

          :client_id ->
            config["client_id"]

          :redirect_uri ->
            config["redirect_uris"] |> List.first()
        end

      {:ok, val}
    else
      {:error, reason} ->
        Logger.error("Failed to ensure authx config #{path |> inspect}: #{inspect(reason)}")
        nil
    end
  end
end
