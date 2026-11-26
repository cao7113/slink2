defmodule SlinkWeb.AshJsonApiRouter do
  use AshJsonApi.Router,
    domains: [Slink.Links],
    open_api: "/open_api"
end
