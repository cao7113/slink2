defmodule Slink.Admins.Domain do
  @moduledoc """
  Domain for administrator access records.

  Kept separate from `Slink.Accounts` so that user records hold identity only.
  """

  use Ash.Domain, otp_app: :slink, extensions: [AshAdmin.Domain]

  admin do
    show? true
  end

  resources do
    resource Slink.Admins.Admin
  end
end
