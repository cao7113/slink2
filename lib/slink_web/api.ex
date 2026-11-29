defmodule SlinkWeb.Api do
  @moduledoc """
  Transport-only Ash domain for JSON:API command endpoints.

  Resources in this domain carry no business logic or persistence. They exist so
  non-CRUD commands can be exposed through AshJsonApi while the business
  resources in `Slink.Links` stay declarative.
  """

  use Ash.Domain, otp_app: :slink, extensions: [AshJsonApi.Domain]

  resources do
    resource SlinkWeb.Api.LinksCommands
  end
end
