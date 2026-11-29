defmodule SlinkWeb.AshJsonApiRouter do
  use AshJsonApi.Router,
    domains: [Slink.Links, SlinkWeb.Api],
    open_api: "/open_api"
end
