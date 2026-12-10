defmodule SlinkWeb.Router do
  use SlinkWeb, :router
  use AshAuthentication.Phoenix.Router
  import AshAdmin.Router

  # The `/` list view is versioned by config: switching implementations is a
  # deploy-time change, so an old module can be kept for rollback. See
  # docs/home.md section 3.2.
  @link_list_live Application.compile_env(
                    :slink,
                    :link_list_live,
                    SlinkWeb.Links.DefaultLive
                  )

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {SlinkWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug :load_from_session
    plug :store_return_to
  end

  pipeline :api do
    plug :accepts, ["json"]
    plug :load_from_bearer
    # plug :set_actor, :user
    plug :set_scope, Slink.Accounts.User

    plug AshAuthentication.Strategy.ApiKey.Plug,
      resource: Slink.Accounts.User,
      # if you want to require an api key to be supplied, set `required?` to true
      required?: false
  end

  pipeline :admin do
    plug SlinkWeb.Auth.RequireAdminPlug
  end

  scope "/", SlinkWeb do
    pipe_through :browser

    ash_authentication_live_session :authenticated_routes,
      on_mount: [{SlinkWeb.Auth.LiveUserAuth, :live_user_required}] do
      # in each liveview, add one of the following at the top of the module:
      #
      # If an authenticated user must be present:
      # on_mount {SlinkWeb.Auth.LiveUserAuth, :live_user_required}
      #
      # If an authenticated user *may* be present:
      # on_mount {SlinkWeb.Auth.LiveUserAuth, :live_user_optional}
      #
      # If an authenticated user must *not* be present:
      # on_mount {SlinkWeb.Auth.LiveUserAuth, :live_no_user}
    end
  end

  # No scope alias here: `@link_list_live` is already a fully-qualified module
  # and the scope alias would otherwise prefix it again.
  scope "/" do
    pipe_through :browser

    ash_authentication_live_session :home_routes,
      on_mount: [{SlinkWeb.Auth.LiveUserAuth, :live_user_optional}] do
      live "/", @link_list_live, :index
    end
  end

  scope "/", SlinkWeb do
    pipe_through :browser

    get "/pages", PageController, :pages
    get "/pages/landing", PageController, :landing
    get "/pages/extension", PageController, :extension

    get "/auth/sign-in-with-return", AuthController, :sign_in_with_return

    auth_routes AuthController, Slink.Accounts.User, path: "/auth"

    sign_out_route AuthController, "/sign-out",
      overrides: [
        SlinkWeb.Auth.AuthenticationOverrides,
        AshAuthentication.Phoenix.Overrides.Default
      ]

    sign_in_route auth_routes_prefix: "/auth",
                  layout: {SlinkWeb.Layouts, :auth},
                  on_mount: [{SlinkWeb.Auth.LiveUserAuth, :live_no_user}],
                  overrides: [
                    SlinkWeb.Auth.AuthenticationOverrides,
                    AshAuthentication.Phoenix.Overrides.Default
                  ]
  end

  scope "/api", SlinkWeb do
    pipe_through :api

    get "/extension/info", ExtensionAuthController, :info
    post "/extension/authx", ExtensionAuthController, :authx
    get "/extension/me", ExtensionAuthController, :me
    delete "/extension/session", ExtensionAuthController, :revoke
  end

  scope "/api/json" do
    pipe_through [:api]

    forward "/swaggerui", OpenApiSpex.Plug.SwaggerUI,
      path: "/api/json/open_api",
      default_model_expand_depth: 4

    forward "/", SlinkWeb.AshJsonApiRouter
  end

  # Enable LiveDashboard in development
  if Application.compile_env(:slink, :dev_routes) do
    # If you want to use the LiveDashboard in production, you should put
    # it behind authentication and allow only admins to access it.
    # If your application does not have an admins-only section yet,
    # you can use Plug.BasicAuth to set up some basic authentication
    # as long as you are also using SSL (which you should anyway).
    import Phoenix.LiveDashboard.Router

    scope "/dev" do
      pipe_through :browser

      live_dashboard "/dashboard", metrics: SlinkWeb.Telemetry
    end
  end

  scope "/" do
    pipe_through [:browser, :admin]

    ash_admin "/admin",
      on_mount: [
        AshAuthentication.Phoenix.LiveSession,
        {SlinkWeb.Auth.LiveAdminAuth, :ash_admin}
      ],
      session: [{AshAuthentication.Phoenix.LiveSession, :generate_session, [nil, []]}]
  end

  defp store_return_to(%{request_path: "/" <> _} = conn, _opts) do
    path = conn.request_path

    skip? =
      conn.assigns[:current_user] ||
        String.starts_with?(path, ["/auth", "/sign-in", "/sign-out", "/dev", "/assets"]) ||
        conn.method != "GET"

    if skip? do
      conn
    else
      return_to = path <> if(conn.query_string == "", do: "", else: "?" <> conn.query_string)

      Plug.Conn.put_session(conn, :return_to, return_to)
    end
  end
end
