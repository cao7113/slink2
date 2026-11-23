defmodule Slink.Secrets do
  use AshAuthentication.Secret

  def secret_for(
        [:authentication, :tokens, :signing_secret],
        Slink.Accounts.User,
        _opts,
        _context
      ) do
    Application.fetch_env(:slink, :token_signing_secret)
  end
end
