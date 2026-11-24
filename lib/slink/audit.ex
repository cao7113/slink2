defmodule Slink.Audit do
  use Ash.Domain, otp_app: :slink, extensions: [AshAdmin.Domain]

  admin do
    show? true
  end

  resources do
    resource Slink.Audit.Event
  end
end
