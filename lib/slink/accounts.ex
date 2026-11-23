defmodule Slink.Accounts do
  use Ash.Domain, otp_app: :slink, extensions: [AshAdmin.Domain]

  admin do
    show? true
  end

  resources do
    resource Slink.Accounts.Token
    resource Slink.Accounts.User
  end
end
