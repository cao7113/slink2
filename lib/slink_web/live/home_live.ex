defmodule SlinkWeb.HomeLive do
  @moduledoc """
  The product home page.

  Visitors see the public link feed. Signed-in users land on the same feed and
  can switch to their personal collection. The page is read-heavy, so the list
  is kept in a LiveView stream and grown with "load more".
  """

  use SlinkWeb, :live_view

  require Ash.Query
  require Logger

  alias Slink.Links
  alias Slink.Links.Link
  alias Slink.Links.UserLink

  @page_size 24

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Public links")
     |> assign(:tab, :discover)
     |> assign(:page, 0)
     |> assign(:more?, false)
     |> assign(:load_error?, false)
     |> stream(:links, [])}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    tab = requested_tab(params["tab"], socket.assigns.current_user)

    {:noreply,
     socket
     |> assign(:tab, tab)
     |> assign(:page_title, page_title(tab))
     |> reload(0)}
  end

  @impl true
  def handle_event("load-more", _params, socket) do
    next_page = socket.assigns.page + 1

    case fetch(socket.assigns.tab, socket.assigns.current_user, next_page) do
      {:ok, items, more?} ->
        {:noreply,
         socket
         |> assign(:page, next_page)
         |> assign(:more?, more?)
         |> assign(:load_error?, false)
         |> stream(:links, items, at: -1)}

      {:error, error} ->
        log_failure("load more links", error)
        {:noreply, assign(socket, :load_error?, true)}
    end
  end

  def handle_event("collect", %{"id" => link_id}, socket) do
    case socket.assigns.current_user do
      nil ->
        {:noreply, redirect(socket, to: ~p"/auth/user/authx")}

      user ->
        {:noreply, collect(socket, user, link_id)}
    end
  end

  def handle_event("uncollect", %{"id" => user_link_id}, socket) do
    case socket.assigns.current_user do
      nil ->
        {:noreply, redirect(socket, to: ~p"/auth/user/authx")}

      user ->
        {:noreply, uncollect(socket, user, user_link_id)}
    end
  end

  def handle_event("retry", _params, socket) do
    {:noreply, reload(socket, 0)}
  end

  defp requested_tab("library", %{}), do: :library
  defp requested_tab(_tab, _user), do: :discover

  defp page_title(:library), do: "My collection"
  defp page_title(:discover), do: "Public links"

  defp reload(socket, page) do
    case fetch(socket.assigns.tab, socket.assigns.current_user, page) do
      {:ok, items, more?} ->
        socket
        |> assign(:page, page)
        |> assign(:more?, more?)
        |> assign(:load_error?, false)
        |> stream(:links, items, reset: true)

      {:error, error} ->
        log_failure("load home links", error)

        socket
        |> assign(:more?, false)
        |> assign(:load_error?, true)
        |> stream(:links, [], reset: true)
    end
  end

  defp fetch(:library, nil, _page), do: {:ok, [], false}

  defp fetch(:discover, actor, page) do
    query =
      Link
      |> Ash.Query.filter(visibility == :public)
      |> Ash.Query.load([:site, :tags])
      |> Ash.Query.sort(updated_at: :desc)

    with {:ok, links, more?} <- read_page(query, actor, page) do
      collected = collected_user_links(actor, links)

      {:ok, Enum.map(links, &discover_item(&1, collected)), more?}
    end
  end

  defp fetch(:library, user, page) do
    query =
      UserLink
      |> Ash.Query.filter(user_id == ^user.id)
      |> Ash.Query.load(link: [:site, :tags])
      |> Ash.Query.sort(favor_at: :desc)

    with {:ok, user_links, more?} <- read_page(query, user, page) do
      {:ok, Enum.map(user_links, &library_item/1), more?}
    end
  end

  # Fetch one extra row to learn whether another page exists without counting.
  defp read_page(query, actor, page) do
    query =
      query
      |> Ash.Query.limit(@page_size + 1)
      |> Ash.Query.offset(page * @page_size)

    case Ash.read(query, domain: Slink.Links, actor: actor) do
      {:ok, results} -> {:ok, Enum.take(results, @page_size), length(results) > @page_size}
      {:error, error} -> {:error, error}
    end
  end

  defp collected_user_links(nil, _links), do: %{}
  defp collected_user_links(_user, []), do: %{}

  defp collected_user_links(user, links) do
    link_ids = Enum.map(links, & &1.id)

    UserLink
    |> Ash.Query.filter(user_id == ^user.id and link_id in ^link_ids)
    |> Ash.Query.select([:id, :link_id])
    |> Ash.read!(domain: Slink.Links, actor: user)
    |> Map.new(&{&1.link_id, &1.id})
  rescue
    _error -> %{}
  end

  defp discover_item(link, collected) do
    %{
      id: link.id,
      link: link,
      library: false,
      collected: Map.has_key?(collected, link.id),
      user_link_id: Map.get(collected, link.id),
      personal_note: nil,
      timestamp: link.updated_at
    }
  end

  defp library_item(user_link) do
    %{
      id: user_link.id,
      link: user_link.link,
      library: true,
      collected: true,
      user_link_id: user_link.id,
      personal_note: user_link.personal_note,
      timestamp: user_link.favor_at
    }
  end

  defp collect(socket, user, link_id) do
    with {:ok, user_link} <- Links.collect_link(user, link_id),
         {:ok, link} <- get_link(link_id, user) do
      item = discover_item(link, %{link.id => user_link.id})

      socket
      |> stream_insert(:links, item)
      |> put_flash(:info, "Saved to your collection")
    else
      {:error, error} ->
        log_failure("collect link", error)
        put_flash(socket, :error, "Could not save this link. Please try again.")
    end
  end

  defp get_link(link_id, actor) do
    Link
    |> Ash.Query.filter(id == ^link_id)
    |> Ash.Query.load([:site, :tags])
    |> Ash.read_one(domain: Slink.Links, actor: actor)
  end

  defp uncollect(socket, user, user_link_id) do
    case Links.uncollect(user, user_link_id) do
      :ok ->
        socket
        |> stream_delete(:links, %{id: user_link_id})
        |> put_flash(:info, "Removed from your collection")

      {:error, error} ->
        log_failure("uncollect link", error)
        put_flash(socket, :error, "Could not remove this link. Please try again.")
    end
  end

  defp log_failure(action, error) do
    Logger.error("HomeLive failed to #{action}: #{inspect(error)}")
  end

  defp empty_title(:library), do: "No saved links yet"
  defp empty_title(:discover), do: "No public links yet"

  defp empty_body(:library),
    do: "Collect something from the public feed, or use the extension while you browse."

  defp empty_body(:discover), do: "The first public link is waiting to be added."

  defp item_host(%{link: %{site: %{host: host}}}) when is_binary(host), do: host

  defp item_host(%{link: %{url: url}}) do
    case URI.parse(url) do
      %URI{host: host} when is_binary(host) -> host
      _uri -> url
    end
  end

  defp item_date(%{timestamp: %DateTime{} = timestamp}),
    do: Calendar.strftime(timestamp, "%Y-%m-%d")

  defp item_date(_item), do: ""

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app flash={@flash} current_user={@current_user}>
      <section class="py-10 sm:py-12">
        <div class="flex flex-col gap-6 border-b border-slate-200/80 pb-6 sm:flex-row sm:items-end sm:justify-between">
          <div class="max-w-xl">
            <p class="text-xs font-semibold uppercase tracking-[0.18em] text-indigo-800">
              {(@tab == :library && "Your collection") || "Everyone's links"}
            </p>
            <h1 class="mt-2 text-3xl font-semibold tracking-tight text-slate-950 sm:text-4xl">
              {(@tab == :library && "My collection") || "Public links"}
            </h1>
            <p class="mt-2 text-sm leading-6 text-slate-600">
              {(@tab == :library && "Everything you saved from the web, latest first.") ||
                "Pages other people chose to keep. Sign in to build your own collection."}
            </p>
          </div>

          <div class="flex flex-wrap items-center gap-3">
            <.link
              id="home-extension-link"
              navigate={~p"/pages/extension"}
              class="inline-flex items-center gap-1.5 rounded-xl border border-slate-200 bg-white px-4 py-2.5 text-sm font-semibold text-slate-700 transition hover:border-slate-300 hover:bg-slate-50"
            >
              <.icon name="hero-puzzle-piece" class="size-4" /> Get the extension
            </.link>

            <a
              :if={!@current_user}
              id="home-sign-in-link"
              href={~p"/auth/user/authx"}
              class="inline-flex items-center gap-1.5 rounded-xl bg-indigo-600 px-4 py-2.5 text-sm font-semibold text-white shadow-sm shadow-indigo-600/20 transition hover:-translate-y-0.5 hover:bg-indigo-500"
            >
              Sign in with Authx <.icon name="hero-arrow-right" class="size-4" />
            </a>
          </div>
        </div>

        <nav :if={@current_user} id="home-tabs" class="mt-6 flex items-center gap-2">
          <.link
            id="home-tab-discover"
            patch={~p"/"}
            aria-current={@tab == :discover && "page"}
            class={[
              "rounded-full px-4 py-2 text-sm font-semibold transition",
              if(@tab == :discover,
                do: "bg-slate-950 text-white",
                else: "text-slate-600 hover:bg-slate-100 hover:text-slate-950"
              )
            ]}
          >
            Public links
          </.link>
          <.link
            id="home-tab-library"
            patch={~p"/?#{[tab: "library"]}"}
            aria-current={@tab == :library && "page"}
            class={[
              "rounded-full px-4 py-2 text-sm font-semibold transition",
              if(@tab == :library,
                do: "bg-slate-950 text-white",
                else: "text-slate-600 hover:bg-slate-100 hover:text-slate-950"
              )
            ]}
          >
            My collection
          </.link>
        </nav>

        <div
          :if={@load_error?}
          id="home-load-error"
          class="mt-6 flex flex-wrap items-center justify-between gap-3 rounded-2xl border border-rose-200 bg-rose-50 px-5 py-4 text-sm text-rose-800"
        >
          <span>Could not load links right now.</span>
          <button
            type="button"
            phx-click="retry"
            class="rounded-lg border border-rose-300 bg-white px-3 py-1.5 text-xs font-semibold text-rose-800 transition hover:bg-rose-100"
          >
            Try again
          </button>
        </div>

        <div id="home-links" phx-update="stream" class="mt-6 space-y-3">
          <div
            :if={!@load_error?}
            id="home-empty"
            class="hidden only:block rounded-2xl border border-dashed border-slate-300 bg-slate-50/70 px-6 py-12 text-center"
          >
            <p class="text-base font-semibold text-slate-900">{empty_title(@tab)}</p>
            <p class="mt-2 text-sm text-slate-600">{empty_body(@tab)}</p>
          </div>

          <article
            :for={{dom_id, item} <- @streams.links}
            id={dom_id}
            class="rounded-2xl border border-slate-200/80 bg-white p-5 transition hover:border-slate-300 hover:shadow-lg hover:shadow-slate-900/5"
          >
            <div class="flex flex-wrap items-start justify-between gap-3">
              <div class="min-w-0">
                <h2 class="text-base font-semibold leading-6 text-slate-950">
                  <a
                    href={item.link.url}
                    target="_blank"
                    rel="noopener noreferrer"
                    class="transition hover:text-indigo-700"
                  >
                    {item.link.title}
                  </a>
                </h2>
                <p class="mt-1 truncate text-xs text-slate-500">{item_host(item)}</p>
              </div>
              <time class="shrink-0 text-xs text-slate-400">{item_date(item)}</time>
            </div>

            <p :if={item.link.desc} class="mt-3 text-sm leading-6 text-slate-600">
              {item.link.desc}
            </p>

            <p
              :if={item.personal_note}
              class="mt-3 rounded-xl bg-amber-50 px-3 py-2 text-sm leading-6 text-amber-900"
            >
              {item.personal_note}
            </p>

            <div class="mt-4 flex flex-wrap items-center gap-2">
              <span
                :for={tag <- item.link.tags}
                class="rounded-full bg-slate-100 px-2.5 py-1 text-[11px] font-medium text-slate-600"
              >
                {tag.name}
              </span>
            </div>

            <div class="mt-4 flex items-center justify-end">
              <%= cond do %>
                <% item.library -> %>
                  <button
                    id={"uncollect-" <> item.user_link_id}
                    type="button"
                    phx-click="uncollect"
                    phx-value-id={item.user_link_id}
                    class="rounded-lg border border-slate-200 px-3 py-1.5 text-xs font-semibold text-slate-600 transition hover:border-rose-200 hover:bg-rose-50 hover:text-rose-700"
                  >
                    Remove
                  </button>
                <% item.collected -> %>
                  <span class="rounded-lg bg-emerald-50 px-3 py-1.5 text-xs font-semibold text-emerald-700">
                    Saved
                  </span>
                <% @current_user -> %>
                  <button
                    id={"collect-" <> item.link.id}
                    type="button"
                    phx-click="collect"
                    phx-value-id={item.link.id}
                    class="rounded-lg bg-slate-950 px-3 py-1.5 text-xs font-semibold text-white transition hover:bg-indigo-700"
                  >
                    Save
                  </button>
                <% true -> %>
              <% end %>
            </div>
          </article>
        </div>

        <div :if={@more? && !@load_error?} class="mt-8 flex justify-center">
          <button
            id="home-load-more"
            type="button"
            phx-click="load-more"
            class="rounded-xl border border-slate-200 bg-white px-5 py-2.5 text-sm font-semibold text-slate-700 transition hover:border-slate-300 hover:bg-slate-50"
          >
            Load more
          </button>
        </div>
      </section>
    </Layouts.app>
    """
  end
end
