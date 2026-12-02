defmodule SlinkWeb.Api.LinksCommands do
  @moduledoc """
  Transport-only resource for links commands (`POST /api/json/links/collect-url`, etc.).

  It has no data or business behavior: its only job is to expose the collection
  commands through AshJsonApi while `Slink.Links.Link` stays a pure domain
  resource. The use case lives in `Slink.Links.Commands.CollectUrl`.
  """

  use Ash.Resource,
    otp_app: :slink,
    domain: SlinkWeb.Api,
    authorizers: [Ash.Policy.Authorizer],
    extensions: [AshJsonApi.Resource]

  json_api do
    type "links_command"

    routes do
      base "/links"
      route :post, "/collect-url", :collect_url
    end
  end

  actions do
    action :collect_url, :map do
      description "Collects a URL for the current user, creating the link when it does not exist."

      argument :url, :string, allow_nil?: false

      argument :link, :map, allow_nil?: true
      argument :user_link, :map, allow_nil?: true

      run fn input, context ->
        args = input.arguments

        # Converts a JSON map with string keys to atom keys.
        # AshJsonApi may deliver :map arguments as string-keyed maps; direct
        # action inputs in tests already use atom keys.
        atomize = fn
          nil ->
            %{}

          map ->
            Map.new(map, fn
              {k, v} when is_atom(k) -> {k, v}
              {k, v} -> {String.to_existing_atom(k), v}
            end)
        end

        opts = [
          link_params: atomize.(args[:link]),
          user_link_params: atomize.(args[:user_link])
        ]

        Slink.Links.Commands.CollectUrl.run(context.actor, args.url, opts)
      end
    end
  end

  policies do
    policy action(:collect_url) do
      authorize_if actor_present()
    end
  end
end
