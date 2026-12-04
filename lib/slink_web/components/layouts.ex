defmodule SlinkWeb.Layouts do
  @moduledoc """
  This module holds layouts and related functionality
  used by your application.
  """
  use SlinkWeb, :html

  # Embed all files in layouts/* within this module.
  # The default root.html.heex file contains the HTML
  # skeleton of your application, namely HTML headers
  # and other static content.
  embed_templates "layouts/*"

  @dev_routes Application.compile_env(:slink, :dev_routes, false)

  @doc """
  Renders your app layout.

  This function is typically invoked from every template,
  and it often contains your application menu, sidebar,
  or similar.

  ## Examples

      <Layouts.app flash={@flash}>
        <h1>Content</h1>
      </Layouts.app>

  """
  attr :flash, :map, required: true, doc: "the map of flash messages"

  attr :current_scope, :map,
    default: nil,
    doc: "the current [scope](https://phoenix.hexdocs.pm/scopes.html)"

  attr :current_user, :map, default: nil
  attr :pinned_links, :list, default: []
  attr :pinned_links_more, :boolean, default: false
  attr :pinned_links_error, :boolean, default: false

  slot :inner_block, required: true

  def app(assigns) do
    assigns =
      assigns
      |> assign(:dev_routes_enabled, @dev_routes)
      |> assign(
        :admin?,
        assigns.current_user && Slink.Admins.admin?(assigns.current_user)
      )

    ~H"""
    <header class="sticky top-0 z-40 border-b border-slate-200/80 bg-white/90 backdrop-blur">
      <nav
        aria-label="Main navigation"
        class="mx-auto flex max-w-7xl items-center justify-between px-5 py-4 sm:px-8"
      >
        <a href="/" class="group flex items-center gap-3" aria-label="Slink home">
          <img
            src={~p"/images/slink.svg"}
            alt=""
            class="size-10 rounded-xl shadow-sm transition-transform duration-200 group-hover:scale-105"
          />
          <span class="flex flex-col">
            <span class="text-xl font-bold leading-none tracking-[-0.055em] text-slate-950">
              Slink
            </span>
            <span class="mt-1 text-[8px] font-semibold tracking-[0.12em] text-slate-500">
              Collect super links you love
            </span>
          </span>
        </a>
        <div class="flex min-w-0 flex-wrap items-center justify-end gap-x-3 gap-y-2 sm:gap-6">
          <a
            href="/"
            class="hidden text-sm font-semibold text-slate-700 transition hover:text-slate-950 sm:block"
          >
            Home
          </a>
          <a
            id="nav-extension-link"
            href="/pages/extension"
            class="hidden text-sm font-semibold text-slate-700 transition hover:text-slate-950 sm:block"
          >
            Extension
          </a>

          <div id="tools" class="nav-tools group relative">
            <button
              id="tools-toggle"
              type="button"
              aria-expanded="false"
              aria-controls="tools-menu"
              class="flex cursor-pointer items-center gap-1 text-sm font-semibold text-slate-600 transition hover:text-slate-950 focus-visible:outline-2 focus-visible:outline-offset-4 focus-visible:outline-indigo-700"
            >
              Tools
              <.icon
                name="hero-chevron-down"
                class="size-4 transition group-hover:rotate-180 group-focus-within:rotate-180"
              />
            </button>
            <div
              id="tools-menu"
              class="nav-tools-menu absolute right-0 top-full z-50 hidden w-48 pt-2"
            >
              <div class="rounded-xl border border-slate-200 bg-white p-1.5 shadow-lg shadow-slate-950/10">
                <a
                  href="/api/json/swaggerui"
                  target="_blank"
                  rel="noopener noreferrer"
                  class="block rounded-lg px-3 py-2 text-sm font-medium text-slate-700 transition hover:bg-slate-100 hover:text-slate-950"
                >
                  API Swagger UI
                </a>
              </div>
              <div
                :if={@dev_routes_enabled}
                class="rounded-xl border border-slate-200 bg-white p-1.5 shadow-lg shadow-slate-950/10"
              >
                <a
                  href="/dev/dashboard"
                  target="_blank"
                  rel="noopener noreferrer"
                  class="block rounded-lg px-3 py-2 text-sm font-medium text-slate-700 transition hover:bg-slate-100 hover:text-slate-950"
                >
                  Live Dashboard
                </a>
              </div>
            </div>
          </div>

          <div :if={@admin?} id="admin-tools" class="nav-tools group relative">
            <button
              id="admin-tools-toggle"
              type="button"
              aria-expanded="false"
              aria-controls="admin-tools-menu"
              class="flex cursor-pointer items-center gap-1 text-sm font-semibold text-slate-600 transition hover:text-slate-950 focus-visible:outline-2 focus-visible:outline-offset-4 focus-visible:outline-indigo-700"
            >
              Admin
              <.icon
                name="hero-chevron-down"
                class="size-4 transition group-hover:rotate-180 group-focus-within:rotate-180"
              />
            </button>
            <div
              id="admin-tools-menu"
              class="nav-tools-menu absolute right-0 top-full z-50 hidden w-48 pt-2"
            >
              <div class="rounded-xl border border-slate-200 bg-white p-1.5 shadow-lg shadow-slate-950/10">
                <a
                  id="admin-dashboard-link"
                  href="/admin"
                  target="_blank"
                  class="block rounded-lg px-3 py-2 text-sm font-medium text-slate-700 transition hover:bg-slate-100 hover:text-slate-950"
                >
                  Dashboard
                </a>
              </div>
            </div>
          </div>

          <%= if @current_user do %>
            <div id="user-tools" class="nav-tools group relative">
              <button
                id="user-tools-toggle"
                type="button"
                aria-expanded="false"
                aria-controls="user-tools-menu"
                class="flex min-w-0 cursor-pointer items-center gap-1 text-sm font-medium text-slate-600 transition hover:text-slate-950 focus-visible:outline-2 focus-visible:outline-offset-4 focus-visible:outline-indigo-700"
              >
                <span
                  id="current-user-email"
                  class="max-w-[9rem] truncate sm:max-w-none"
                  title={@current_user.email}
                >
                  {@current_user.email}
                </span>
                <span :if={@admin?} id="current-user-admin" class="shrink-0 text-slate-500">
                  (admin)
                </span>
                <.icon
                  name="hero-chevron-down"
                  class="size-4 transition group-hover:rotate-180 group-focus-within:rotate-180"
                />
              </button>
              <div
                id="user-tools-menu"
                class="nav-tools-menu absolute right-0 top-full z-50 hidden w-48 pt-2"
              >
                <div class="rounded-xl border border-slate-200 bg-white p-1.5 shadow-lg shadow-slate-950/10">
                  <a
                    id="oidc-authorization-link"
                    href={Application.fetch_env!(:slink, :oidc_authorization_url)}
                    target="_blank"
                    rel="noopener noreferrer"
                    class="block rounded-lg px-3 py-2 text-sm font-medium text-slate-700 transition hover:bg-slate-100 hover:text-slate-950"
                  >
                    OIDC Grants
                  </a>
                  <.link
                    id="sign-out-link"
                    href="/sign-out"
                    method="delete"
                    class="block rounded-lg px-3 py-2 text-sm font-medium text-slate-700 transition hover:bg-slate-100 hover:text-slate-950"
                  >
                    Sign out
                  </.link>
                </div>
              </div>
            </div>
          <% else %>
            <a
              id="sign-in-link"
              href="/auth/user/authx"
              class="inline-flex items-center gap-1.5 rounded-xl bg-indigo-600 px-4 py-2.5 text-sm font-semibold text-white shadow-sm shadow-indigo-600/20 transition hover:-translate-y-0.5 hover:bg-indigo-500 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-indigo-700"
            >
              Sign in with Authx
            </a>
          <% end %>

          <.theme_toggle />
        </div>
      </nav>
    </header>

    <div
      :if={@current_user}
      id="pinned-toolbar"
      class="border-b border-slate-200/70 bg-slate-50/80"
    >
      <div class="mx-auto flex max-w-7xl items-center gap-3 px-5 sm:px-8">
        <.link
          id="pinned-toolbar-home"
          navigate={~p"/?scope=pinned"}
          aria-label="Open your Pinned list"
          title="Pin to keep this link in your Pinned list"
          class="flex size-8 shrink-0 items-center justify-center rounded-lg text-indigo-600 transition hover:bg-indigo-100 hover:text-indigo-800 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-indigo-600"
        >
          <.icon name="hero-map-pin" class="size-4" />
        </.link>
        <nav
          aria-label="Pinned links"
          class="flex min-w-0 flex-1 items-center gap-2 overflow-x-auto py-2"
        >
          <div
            :for={item <- @pinned_links}
            id={"pinned-toolbar-item-#{item.id}"}
            class="group inline-flex max-w-52 shrink-0 items-center rounded-lg border border-slate-200 bg-white shadow-sm transition hover:-translate-y-0.5 hover:border-indigo-200 hover:shadow"
          >
            <a
              id={"pinned-toolbar-link-#{item.id}"}
              href={item.link.url}
              target="_blank"
              rel="noopener noreferrer"
              title={item.display_title}
              class="inline-flex min-w-0 flex-1 items-center gap-1.5 rounded-l-lg px-2.5 py-1.5 text-sm font-medium text-slate-700 transition hover:text-indigo-700 focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-indigo-600"
            >
              <span class="relative size-4 shrink-0">
                <.icon
                  name="hero-link"
                  class="absolute inset-0 size-4 text-slate-400"
                />
                <img
                  :if={safe_favicon_url(item.link.site)}
                  id={"pinned-toolbar-favicon-#{item.id}"}
                  src={safe_favicon_url(item.link.site)}
                  alt=""
                  phx-hook=".PinnedFavicon"
                  phx-update="ignore"
                  class="relative size-4 rounded-sm bg-white object-contain"
                />
              </span>
              <span class="min-w-0 truncate">{item.display_title}</span>
            </a>
            <button
              id={"pinned-toolbar-unpin-#{item.id}"}
              type="button"
              phx-click="unpin-link"
              phx-value-id={item.id}
              aria-label={"Unpin #{item.display_title}"}
              title="Unpin to remove this link from your Pinned list"
              class="mr-1 inline-flex size-6 shrink-0 items-center justify-center rounded-md text-slate-400 transition hover:bg-rose-50 hover:text-rose-700 focus-visible:outline-2 focus-visible:outline-offset-1 focus-visible:outline-indigo-600 sm:opacity-0 sm:group-hover:opacity-100 sm:group-focus-within:opacity-100"
            >
              <.icon name="hero-x-mark" class="size-3.5" />
            </button>
          </div>
          <span
            :if={@pinned_links == [] and not @pinned_links_error}
            id="pinned-toolbar-empty"
            class="px-2 text-sm text-slate-500"
          >
            Pin links to keep them handy
          </span>
          <span
            :if={@pinned_links_error}
            id="pinned-toolbar-error"
            role="status"
            class="px-2 text-sm text-rose-700"
          >
            Could not load pinned links
          </span>
        </nav>
        <.link
          :if={@pinned_links_more}
          id="pinned-toolbar-more"
          navigate={~p"/?scope=pinned"}
          class="shrink-0 rounded-lg px-2 py-1.5 text-sm font-semibold text-indigo-700 transition hover:bg-indigo-50 hover:text-indigo-900"
        >
          View all
        </.link>
      </div>
    </div>

    <main class="mx-auto max-w-7xl px-5 sm:px-8">
      {render_slot(@inner_block)}
    </main>

    <.flash_group flash={@flash} />
    """
  end

  defp safe_favicon_url(%Slink.Links.Site{favicon_url: favicon_url})
       when is_binary(favicon_url) do
    case URI.parse(favicon_url) do
      %URI{scheme: "https", host: host, userinfo: nil} when is_binary(host) -> favicon_url
      _other -> nil
    end
  end

  defp safe_favicon_url(_site), do: nil

  @doc """
  Shows the flash group with standard titles and content.

  ## Examples

      <.flash_group flash={@flash} />
  """
  attr :flash, :map, required: true, doc: "the map of flash messages"
  attr :id, :string, default: "flash-group", doc: "the optional id of flash container"

  def flash_group(assigns) do
    ~H"""
    <div id={@id} aria-live="polite">
      <.flash kind={:info} flash={@flash} />
      <.flash kind={:error} flash={@flash} />

      <.flash
        id="client-error"
        kind={:error}
        title={gettext("We can't find the internet")}
        phx-disconnected={
          show(".phx-client-error #client-error")
          |> JS.remove_attribute("hidden", to: ".phx-client-error #client-error")
        }
        phx-connected={hide("#client-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Attempting to reconnect")}
        <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>

      <.flash
        id="server-error"
        kind={:error}
        title={gettext("Something went wrong!")}
        phx-disconnected={
          show(".phx-server-error #server-error")
          |> JS.remove_attribute("hidden", to: ".phx-server-error #server-error")
        }
        phx-connected={hide("#server-error") |> JS.set_attribute({"hidden", ""})}
        hidden
      >
        {gettext("Attempting to reconnect")}
        <.icon name="hero-arrow-path" class="ml-1 size-3 motion-safe:animate-spin" />
      </.flash>
    </div>
    """
  end

  @doc """
  Provides dark vs light theme toggle based on themes defined in app.css.

  See <head> in root.html.heex which applies the theme before page load.
  """
  def theme_toggle(assigns) do
    ~H"""
    <div class="card relative flex flex-row items-center border-2 border-base-300 bg-base-300 rounded-full">
      <div class="absolute w-1/3 h-full rounded-full border-1 border-base-200 bg-base-100 brightness-200 left-0 [[data-theme=light]_&]:left-1/3 [[data-theme=dark]_&]:left-2/3 [[data-theme-source=system]_&]:!left-0 transition-[left]" />

      <button
        class="flex p-2 cursor-pointer w-1/3"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="system"
      >
        <.icon name="hero-computer-desktop-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>

      <button
        class="flex p-2 cursor-pointer w-1/3"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="light"
      >
        <.icon name="hero-sun-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>

      <button
        class="flex p-2 cursor-pointer w-1/3"
        phx-click={JS.dispatch("phx:set-theme")}
        data-phx-theme="dark"
      >
        <.icon name="hero-moon-micro" class="size-4 opacity-75 hover:opacity-100" />
      </button>
    </div>
    """
  end
end
