defmodule SlinkWeb.Api.LinksCommands do
  @moduledoc """
  Transport-only resource for links commands (`POST /api/json/links/collect-url`, etc.).

  It has no data or business behavior: its only job is to expose the collection
  commands through AshJsonApi while `Slink.Links.Link` stays a pure domain
  resource. The use case lives in `Slink.Links.collect/3`.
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

      # Structured parameters (preferred)
      argument :link, :map, allow_nil?: true
      argument :user_link, :map, allow_nil?: true

      # Legacy flat parameters (deprecated, kept for backward compatibility)
      argument :title, :string, allow_nil?: true, constraints: [max_length: 300]
      argument :desc, :string, allow_nil?: true, constraints: [max_length: 5000]
      argument :tag_names, {:array, :string}, allow_nil?: true
      argument :personal_note, :string, allow_nil?: true, constraints: [max_length: 2000]

      run fn input, context ->
        args = input.arguments
        url = args.url

        # Converts a JSON map with string keys to atom keys.
        # AshJsonApi may deliver :map arguments as string-keyed maps.
        atomize = fn
          nil -> nil
          map -> Map.new(map, fn {k, v} -> {String.to_existing_atom(k), v} end)
        end

        link_params = atomize.(args[:link])
        user_link_params = atomize.(args[:user_link])

        opts =
          if link_params || user_link_params do
            [
              link_params: link_params || %{},
              user_link_params: user_link_params || %{}
            ]
          else
            # Legacy path: pass through flat opts, filtering nils
            args
            |> Map.take([:title, :desc, :tag_names, :personal_note])
            |> Enum.reject(fn {_k, v} -> is_nil(v) end)
          end

        Slink.Links.Commands.CollectUrl.run(context.actor, url, opts)
      end
    end
  end

  policies do
    policy action(:collect_url) do
      authorize_if actor_present()
    end
  end
end
