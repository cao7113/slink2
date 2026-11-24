defmodule Slink.Accounts.UserIdentity do
  use Ash.Resource,
    otp_app: :slink,
    domain: Slink.Accounts,
    data_layer: AshPostgres.DataLayer,
    extensions: [AshAuthentication.UserIdentity]

  user_identity do
    user_resource Slink.Accounts.User
  end

  postgres do
    table "user_identities"
    repo Slink.Repo
  end
end
