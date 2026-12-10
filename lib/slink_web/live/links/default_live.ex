defmodule SlinkWeb.Links.DefaultLive do
  @moduledoc """
  The default view of the merged link feed at `/`.

  Every row is a `Slink.Links.Queries.FeedItem`: a shared link plus the
  signed-in user's personal layer. Scope and sort come from URL params;
  visitors get the public feed and are sent to sign in when they try to
  collect. The list is a LiveView stream grown with "load more".
  """

  use SlinkWeb, :live_view

  require Logger

  alias Slink.Links
  alias Slink.Links.Queries.Feed
  alias Slink.Links.Queries.FeedItem
  alias Slink.Links.Queries.Sidebar
  alias Slink.Links.UserLink

  @page_size 20
  @auto_page_limit 3

  @impl true
  def mount(_params, _session, socket) do
    {:ok,
     socket
     |> assign(:page_title, "Links")
     |> assign(:page_size, @page_size)
     |> assign(:auto_page_limit, @auto_page_limit)
     |> assign(:scope, :all)
     |> assign(:sort, :updated)
     |> assign(:direction, :desc)
     |> assign(:page, 0)
     |> assign(:more?, false)
     |> assign(:load_error?, false)
     |> assign(:loaded?, false)
     |> assign(:loaded_ids, MapSet.new())
     |> assign(:display_numbers, %{})
     |> assign(:panel_item, nil)
     |> assign(:panel_in_list?, false)
     |> assign(:pending_uncollect, nil)
     |> assign(:pending_delete, nil)
     |> assign(:pinned_toolbar_items, [])
     |> assign(:pinned_toolbar_more, false)
     |> assign(:pinned_toolbar_error, false)
     |> assign(:tags, [])
     |> assign(:tag_summaries, %{hot: [], latest: []})
     |> assign(:tag_tab, :hot)
     |> assign(:tag_load_error?, false)
     |> assign(:site_summaries, %{hot: [], latest: []})
     |> assign(:site_tab, :hot)
     |> assign(:site_load_error?, false)
     |> assign(:site, nil)
     |> assign(:q, nil)
     |> assign(:filters, empty_filters())
     |> assign(:search_form, search_form(nil))
     |> assign(:editing_link_id, nil)
     |> assign(:edit_form, nil)
     |> assign(:personal_save_state, :idle)
     |> assign(:tag_name, "")
     |> stream_configure(:links, dom_id: &"link-#{&1.id}")
     |> stream(:links, [])
     |> load_sidebar_summaries()
     |> load_pinned_toolbar()}
  end

  @impl true
  def handle_params(params, _uri, socket) do
    # `?tab=` is deliberately ignored (F7): old links land on the default view.
    %{scope: scope, sort: sort, direction: direction, tags: tags, site: site, q: q} =
      Feed.normalize(socket.assigns.current_user, params)

    list_changed? =
      scope != socket.assigns.scope or sort != socket.assigns.sort or
        direction != socket.assigns.direction or
        tags != socket.assigns.tags or site != socket.assigns.site or
        q != socket.assigns.q

    socket =
      socket
      |> assign(:scope, scope)
      |> assign(:sort, sort)
      |> assign(:direction, direction)
      |> assign(:tags, tags)
      |> assign(:site, site)
      |> assign(:q, q)
      |> assign(:filters, %{tags: tags, site: site, q: q})
      |> assign(:search_form, search_form(q))
      |> assign(:page_title, page_title(scope))

    socket =
      if socket.assigns.editing_link_id &&
           socket.assigns.editing_link_id != params["link"] do
        socket
        |> assign(:editing_link_id, nil)
        |> assign(:edit_form, nil)
      else
        socket
      end

    socket =
      if list_changed? or not socket.assigns.loaded? do
        socket
        |> assign(:loaded?, true)
        |> assign(:editing_link_id, nil)
        |> assign(:edit_form, nil)
        |> reload(0)
      else
        socket
      end

    # Only the panel follows `?link=`; the list is not refetched for it.
    {:noreply, load_panel(socket, params["link"])}
  end

  @impl true
  def handle_event("load-more", _params, socket) do
    {:noreply, load_next_page(socket)}
  end

  def handle_event("auto-load-more", _params, socket) do
    socket =
      if auto_load_more?(socket) do
        load_next_page(socket)
      else
        socket
      end

    {:noreply, socket}
  end

  def handle_event("select-tag-tab", %{"tab" => "hot"}, socket) do
    {:noreply, assign(socket, :tag_tab, :hot)}
  end

  def handle_event("select-tag-tab", %{"tab" => "latest"}, socket) do
    {:noreply, assign(socket, :tag_tab, :latest)}
  end

  def handle_event("select-tag-tab", _params, socket) do
    Logger.warning("DefaultLive ignored an invalid tag sidebar tab")
    {:noreply, socket}
  end

  def handle_event("select-site-tab", %{"tab" => "hot"}, socket) do
    {:noreply, assign(socket, :site_tab, :hot)}
  end

  def handle_event("select-site-tab", %{"tab" => "latest"}, socket) do
    {:noreply, assign(socket, :site_tab, :latest)}
  end

  def handle_event("select-site-tab", _params, socket) do
    Logger.warning("DefaultLive ignored an invalid site sidebar tab")
    {:noreply, socket}
  end

  def handle_event("collect", %{"id" => link_id}, socket) do
    case socket.assigns.current_user do
      nil -> {:noreply, redirect(socket, to: ~p"/auth/user/authx")}
      user -> {:noreply, collect(socket, user, link_id)}
    end
  end

  def handle_event("pin-link", %{"id" => link_id}, socket) do
    case socket.assigns.current_user do
      nil -> {:noreply, redirect(socket, to: ~p"/auth/user/authx")}
      user -> {:noreply, pin_link(socket, user, link_id)}
    end
  end

  def handle_event("unpin-link", %{"id" => link_id}, socket) do
    case socket.assigns.current_user do
      nil -> {:noreply, redirect(socket, to: ~p"/auth/user/authx")}
      user -> {:noreply, unpin_link(socket, user, link_id)}
    end
  end

  def handle_event("uncollect", %{"id" => user_link_id, "link-id" => link_id}, socket) do
    case socket.assigns.current_user do
      nil ->
        {:noreply, redirect(socket, to: ~p"/auth/user/authx")}

      _user ->
        {:noreply,
         assign(socket, :pending_uncollect, %{
           user_link_id: user_link_id,
           link_id: link_id
         })}
    end
  end

  def handle_event("confirm-uncollect", _params, socket) do
    case {socket.assigns.current_user, socket.assigns.pending_uncollect} do
      {nil, _pending} ->
        {:noreply, redirect(socket, to: ~p"/auth/user/authx")}

      {user, %{user_link_id: user_link_id, link_id: link_id}} ->
        socket = assign(socket, :pending_uncollect, nil)
        {:noreply, uncollect(socket, user, user_link_id, link_id)}

      {_user, nil} ->
        {:noreply, put_flash(socket, :error, "This confirmation expired. Please try again.")}
    end
  end

  def handle_event("cancel-uncollect", _params, socket) do
    {:noreply, assign(socket, :pending_uncollect, nil)}
  end

  def handle_event("delete-link", %{"id" => link_id}, socket) do
    case socket.assigns.current_user do
      nil ->
        {:noreply, redirect(socket, to: ~p"/auth/user/authx")}

      user ->
        case Feed.item(user, link_id, socket.assigns.sort) do
          {:ok, %FeedItem{} = item} ->
            if can_delete?(item.link, user) do
              index = max(Map.get(socket.assigns.display_numbers, link_id, 1) - 1, 0)

              {:noreply,
               assign(socket, :pending_delete, %{
                 id: link_id,
                 title: item.display_title,
                 index: index
               })}
            else
              {:noreply,
               put_flash(socket, :error, "You do not have permission to delete this link.")}
            end

          {:ok, nil} ->
            {:noreply, put_flash(socket, :error, "This link is no longer available.")}

          {:error, error} ->
            log_failure("check link delete permission", error)

            {:noreply,
             put_flash(socket, :error, "Could not check delete permission. Please try again.")}
        end
    end
  end

  def handle_event("confirm-delete", _params, socket) do
    case {socket.assigns.current_user, socket.assigns.pending_delete} do
      {nil, _pending_delete} ->
        {:noreply, redirect(socket, to: ~p"/auth/user/authx")}

      {user, %{id: link_id, title: title, index: index}} ->
        socket = assign(socket, :pending_delete, nil)

        case Links.delete_link(user, link_id) do
          :ok ->
            socket =
              socket
              |> reload_loaded_pages()
              |> put_flash(:info, "Deleted link \"#{title}\"")

            socket =
              case socket.assigns.panel_item do
                %FeedItem{id: ^link_id} ->
                  push_patch(
                    socket,
                    to:
                      feed_path(
                        socket.assigns.scope,
                        socket.assigns.sort,
                        socket.assigns.filters,
                        socket.assigns.direction
                      )
                  )

                _other ->
                  socket
              end

            {:noreply, push_event(socket, "feed-select-index", %{index: index})}

          {:error, error} ->
            log_failure("delete link", error)

            {:noreply,
             put_flash(
               socket,
               :error,
               "Could not delete this link. Please check your permissions and try again."
             )}
        end

      {_user, nil} ->
        {:noreply, put_flash(socket, :error, "This confirmation expired. Please try again.")}
    end
  end

  def handle_event("cancel-delete", _params, socket) do
    {:noreply, assign(socket, :pending_delete, nil)}
  end

  def handle_event("retry", _params, socket) do
    {:noreply, reload(socket, 0)}
  end

  def handle_event("open-panel", %{"id" => link_id}, socket) do
    socket = close_editor(socket, socket.assigns.current_user)

    path =
      case socket.assigns.panel_item do
        %FeedItem{id: ^link_id} ->
          feed_path(
            socket.assigns.scope,
            socket.assigns.sort,
            socket.assigns.filters,
            socket.assigns.direction
          )

        _other ->
          panel_path(
            socket.assigns.scope,
            socket.assigns.sort,
            socket.assigns.filters,
            link_id,
            socket.assigns.direction
          )
      end

    {:noreply, push_patch(socket, to: path)}
  end

  def handle_event("close-panel", _params, socket) do
    socket = close_editor(socket, socket.assigns.current_user)

    {:noreply,
     push_patch(
       socket,
       to:
         feed_path(
           socket.assigns.scope,
           socket.assigns.sort,
           socket.assigns.filters,
           socket.assigns.direction
         )
     )}
  end

  def handle_event("url-copied", _params, socket) do
    {:noreply, put_flash(socket, :info, "Link copied")}
  end

  def handle_event("scope-switch-blocked", _params, socket) do
    {:noreply,
     put_flash(
       socket,
       :info,
       "Close the expanded editor before switching scopes. Press Esc; if a field is focused, press it again."
     )}
  end

  def handle_event("search", %{"search" => %{"q" => q}}, socket) do
    apply_search(socket, q, false)
  end

  def handle_event("search-change", %{"search" => %{"q" => q}}, socket) do
    apply_search(socket, q, true)
  end

  def handle_event("save-personal", %{"link_id" => link_id, "personal" => params}, socket) do
    case socket.assigns.current_user do
      nil ->
        {:noreply, redirect(socket, to: ~p"/auth/user/authx")}

      user ->
        if socket.assigns.editing_link_id == link_id do
          {:noreply,
           persist_personal(assign(socket, :personal_save_state, :saving), user, link_id, params)}
        else
          {:noreply, socket}
        end
    end
  end

  def handle_event(
        "save-personal-field",
        %{"id" => link_id, "field" => field, "value" => value},
        socket
      )
      when field in ["title", "note"] do
    case socket.assigns.current_user do
      nil ->
        {:noreply, redirect(socket, to: ~p"/auth/user/authx")}

      user ->
        case {socket.assigns.editing_link_id == link_id, socket.assigns.edit_form} do
          {true, %Phoenix.HTML.Form{params: current_params}} ->
            if Map.get(current_params, field) == value do
              {:noreply, assign(socket, :personal_save_state, :saved)}
            else
              params = Map.put(current_params, field, value)

              {:noreply,
               persist_personal(
                 assign(socket, :personal_save_state, :saving),
                 user,
                 link_id,
                 params
               )}
            end

          _stale_event ->
            {:noreply, socket}
        end
    end
  end

  def handle_event("save-personal-field", _params, socket) do
    {:noreply,
     socket
     |> assign(:personal_save_state, :error)
     |> put_flash(:error, "Could not save your changes. Please reopen the editor.")}
  end

  def handle_event("add-tag", %{"link_id" => link_id, "tag" => %{"tag_name" => tag_name}}, socket) do
    case socket.assigns.current_user do
      nil ->
        {:noreply, redirect(socket, to: ~p"/auth/user/authx")}

      user ->
        tag_name = String.trim(tag_name)

        if tag_name == "" do
          {:noreply, put_flash(socket, :error, "Enter a tag to add.")}
        else
          case tag_item(socket, user, link_id) do
            {:ok, %FeedItem{} = item} ->
              if can_edit_tags?(item.link, user) do
                names = Enum.map(item.link.tags, &to_string(&1.name)) ++ [tag_name]

                message =
                  "Added tag \"#{tag_name}\" to \"#{item.display_title}\""

                {:noreply, save_link_tags(socket, user, item, names, tag_name, message)}
              else
                {:noreply,
                 put_flash(socket, :error, "You do not have permission to edit these tags.")}
              end

            {:ok, nil} ->
              {:noreply, put_flash(socket, :error, "This link is no longer available.")}

            {:error, error} ->
              log_failure("load link tags", error)

              {:noreply,
               socket
               |> assign(:tag_name, tag_name)
               |> put_flash(:error, "Could not load this link to edit its tags.")}
          end
        end
    end
  end

  def handle_event("remove-tag", %{"link-id" => link_id, "tag-name" => tag_name}, socket) do
    case socket.assigns.current_user do
      nil ->
        {:noreply, redirect(socket, to: ~p"/auth/user/authx")}

      user ->
        case tag_item(socket, user, link_id) do
          {:ok, %FeedItem{} = item} ->
            if can_edit_tags?(item.link, user) do
              names =
                item.link.tags
                |> Enum.reject(
                  &(String.downcase(to_string(&1.name)) == String.downcase(tag_name))
                )
                |> Enum.map(&to_string(&1.name))

              message = "Removed tag \"#{tag_name}\" from \"#{item.display_title}\""
              {:noreply, save_link_tags(socket, user, item, names, "", message)}
            else
              {:noreply,
               put_flash(socket, :error, "You do not have permission to edit these tags.")}
            end

          {:ok, nil} ->
            {:noreply, put_flash(socket, :error, "This link is no longer available.")}

          {:error, error} ->
            log_failure("load link tags", error)

            {:noreply, put_flash(socket, :error, "Could not load this link to edit its tags.")}
        end
    end
  end

  defp apply_search(socket, q, replace?) do
    filters = %{socket.assigns.filters | q: blank_to_nil(q)}

    if filters.q == socket.assigns.filters.q do
      {:noreply, socket}
    else
      {:noreply,
       push_patch(socket,
         to:
           feed_path(
             socket.assigns.scope,
             socket.assigns.sort,
             filters,
             socket.assigns.direction
           ),
         replace: replace?
       )}
    end
  end

  defp tag_item(socket, user, link_id) do
    case socket.assigns.panel_item do
      %FeedItem{id: ^link_id} = item -> {:ok, item}
      _other -> Feed.item(user, link_id, socket.assigns.sort)
    end
  end

  defp persist_personal(socket, user, link_id, params) do
    shared_title = panel_shared_title(socket, link_id)

    attrs = %{
      title: private_title(params["title"], shared_title),
      personal_note: blank_to_nil(params["note"])
    }

    current_attrs =
      case socket.assigns.edit_form do
        %Phoenix.HTML.Form{params: current_params} ->
          %{
            title: private_title(current_params["title"], shared_title),
            personal_note: blank_to_nil(current_params["note"])
          }

        _no_editor ->
          nil
      end

    if current_attrs == attrs do
      assign(socket, :personal_save_state, :saved)
    else
      case Links.update_user_link(user, link_id, attrs) do
        {:ok, %UserLink{} = user_link} ->
          socket
          |> assign(:edit_form, personal_form(user_link))
          |> assign(:personal_save_state, :saved)
          |> refresh_item(user, link_id)
          |> clear_flash(:error)

        {:error, error} ->
          log_failure("update personal details", error)

          socket
          |> assign(:edit_form, to_form(params, as: :personal))
          |> assign(:personal_save_state, :error)
          |> put_flash(:error, "Could not save your changes. Please check the fields.")
      end
    end
  end

  defp save_link_tags(socket, user, item, tag_names, input_value, success_message) do
    case Links.update_link(user, item.link, %{tag_names: tag_names}) do
      {:ok, _link} ->
        socket
        |> assign(:tag_name, "")
        |> refresh_item(user, item.id)
        |> clear_flash(:error)
        |> load_sidebar_summaries()
        |> put_flash(:info, success_message)

      {:error, error} ->
        log_failure("update link tags", error)

        socket
        |> assign(:tag_name, input_value)
        |> put_flash(:error, "Could not save these tags. Please check the tag names.")
    end
  end

  defp reload(socket, page) do
    case fetch(socket, page) do
      {:ok, items, more?} ->
        socket
        |> assign(:page, page)
        |> assign(:more?, more?)
        |> assign(:load_error?, false)
        |> assign(:loaded_ids, MapSet.new(items, & &1.id))
        |> assign(:display_numbers, display_numbers(items, page))
        |> stream(:links, items, reset: true)
        |> refresh_panel_visibility()

      {:error, error} ->
        log_failure("load feed", error)

        socket
        |> assign(:more?, false)
        |> assign(:load_error?, true)
        |> assign(:loaded_ids, MapSet.new())
        |> assign(:display_numbers, %{})
        |> stream(:links, [], reset: true)
        |> refresh_panel_visibility()
    end
  end

  defp reload_loaded_pages(socket) do
    current_page = socket.assigns.page

    # Refetch the loaded window so the next feed item fills the deleted row's slot.
    case Enum.reduce_while(0..current_page, {:ok, [], 0, false}, fn page,
                                                                    {:ok, items, last_page,
                                                                     _more?} ->
           case fetch(socket, page) do
             {:ok, [], _more?} ->
               {:cont, {:ok, items, last_page, false}}

             {:ok, page_items, more?} ->
               {:cont, {:ok, items ++ page_items, page, more?}}

             {:error, error} ->
               {:halt, {:error, error}}
           end
         end) do
      {:ok, items, last_page, more?} ->
        socket
        |> assign(:page, last_page)
        |> assign(:more?, more?)
        |> assign(:load_error?, false)
        |> assign(:loaded_ids, MapSet.new(items, & &1.id))
        |> assign(:display_numbers, display_numbers(items, 0))
        |> stream(:links, items, reset: true)
        |> refresh_panel_visibility()

      {:error, error} ->
        log_failure("reload feed after deleting a link", error)

        socket
        |> assign(:more?, false)
        |> assign(:load_error?, true)
        |> assign(:loaded_ids, MapSet.new())
        |> assign(:display_numbers, %{})
        |> stream(:links, [], reset: true)
        |> refresh_panel_visibility()
    end
  end

  defp load_next_page(socket) do
    if socket.assigns.more? and not socket.assigns.load_error? do
      next_page = socket.assigns.page + 1

      case fetch(socket, next_page) do
        {:ok, items, more?} ->
          socket
          |> assign(:page, next_page)
          |> assign(:more?, more?)
          |> assign(:load_error?, false)
          |> assign(
            :loaded_ids,
            MapSet.union(socket.assigns.loaded_ids, MapSet.new(items, & &1.id))
          )
          |> assign(
            :display_numbers,
            Map.merge(socket.assigns.display_numbers, display_numbers(items, next_page))
          )
          |> stream(:links, items, at: -1)
          |> refresh_panel_visibility()

        {:error, error} ->
          log_failure("load more links", error)
          assign(socket, :load_error?, true)
      end
    else
      socket
    end
  end

  defp auto_load_more?(socket) do
    socket.assigns.more? and not socket.assigns.load_error? and
      socket.assigns.page < socket.assigns.auto_page_limit - 1
  end

  defp display_numbers(items, page) do
    items
    |> Enum.with_index(page * @page_size + 1)
    |> Map.new(fn {item, number} -> {item.id, number} end)
  end

  defp fetch(socket, page) do
    %{scope: scope, sort: sort, direction: direction, tags: tags, site: site, q: q} =
      socket.assigns

    Feed.page(
      socket.assigns.current_user,
      %{scope: scope, sort: sort, direction: direction, tags: tags, site: site, q: q, page: page},
      page_size: @page_size
    )
  end

  defp collect(socket, user, link_id) do
    case Links.get_user_link(user, link_id) do
      {:ok, %UserLink{collected_at: %DateTime{}}} ->
        case Links.collect_link(user, link_id) do
          {:ok, %UserLink{collected_at: %DateTime{} = collected_at}} ->
            socket =
              if socket.assigns.scope == :collected do
                reload(socket, 0)
              else
                refresh_item(socket, user, link_id)
              end

            put_flash(socket, :info, "Collected again at #{panel_date(collected_at)}")

          {:error, error} ->
            log_failure("refresh collected link", error)
            put_flash(socket, :error, "Could not collect this link. Please try again.")
        end

      {:ok, _personal_link} ->
        collect_new(socket, user, link_id)

      {:error, error} ->
        log_failure("check collected link", error)
        put_flash(socket, :error, "Could not check this link. Please try again.")
    end
  end

  defp pin_link(socket, user, link_id) do
    case Links.pin_link(user, link_id) do
      {:ok, _user_link} ->
        socket =
          if socket.assigns.scope == :pinned do
            socket
            |> reload(0)
            |> put_flash(:info, "Pinned")
          else
            replace_item(socket, user, link_id, "Pinned")
          end

        load_pinned_toolbar(socket)

      {:error, error} ->
        log_failure("pin link", error)
        put_flash(socket, :error, "Could not pin this link. Please try again.")
    end
  end

  defp unpin_link(socket, user, link_id) do
    case Links.unpin_link(user, link_id) do
      :ok ->
        socket =
          if socket.assigns.scope == :pinned do
            socket
            |> assign(:loaded_ids, MapSet.delete(socket.assigns.loaded_ids, link_id))
            |> assign(:display_numbers, Map.delete(socket.assigns.display_numbers, link_id))
            |> stream_delete(:links, %{id: link_id})
            |> refresh_panel(user, link_id)
            |> put_flash(:info, "Unpinned")
          else
            replace_item(socket, user, link_id, "Unpinned")
          end

        load_pinned_toolbar(socket)

      {:error, error} ->
        log_failure("unpin link", error)
        put_flash(socket, :error, "Could not unpin this link. Please try again.")
    end
  end

  defp collect_new(socket, user, link_id) do
    with {:ok, _user_link} <- Links.collect_link(user, link_id) do
      socket = close_editor_if(socket, link_id)

      cond do
        socket.assigns.scope == :uncollected ->
          socket
          |> assign(:loaded_ids, MapSet.delete(socket.assigns.loaded_ids, link_id))
          |> assign(:display_numbers, Map.delete(socket.assigns.display_numbers, link_id))
          |> stream_delete(:links, %{id: link_id})
          |> refresh_panel(user, link_id)
          |> put_flash(:info, "Collected")

        true ->
          replace_item(socket, user, link_id, "Collected")
      end
    else
      {:error, error} ->
        log_failure("collect link", error)
        put_flash(socket, :error, "Could not collect this link. Please try again.")
    end
  end

  defp uncollect(socket, user, user_link_id, link_id) do
    case Links.uncollect(user, user_link_id) do
      :ok ->
        socket = close_editor_if(socket, link_id)

        cond do
          socket.assigns.scope == :collected ->
            socket
            |> assign(:loaded_ids, MapSet.delete(socket.assigns.loaded_ids, link_id))
            |> assign(:display_numbers, Map.delete(socket.assigns.display_numbers, link_id))
            |> stream_delete(:links, %{id: link_id})
            |> refresh_panel(user, link_id)
            |> put_flash(:info, "Uncollected")

          true ->
            replace_item(socket, user, link_id, "Uncollected")
        end

      {:error, error} ->
        log_failure("uncollect link", error)
        put_flash(socket, :error, "Could not uncollect this link. Please try again.")
    end
  end

  # Re-read just this row so the personal layer and timestamp follow the same
  # rules as a fresh page load.
  defp replace_item(socket, user, link_id, message) do
    case Feed.item(user, link_id, socket.assigns.sort) do
      {:ok, %FeedItem{} = item} ->
        socket
        |> assign(:loaded_ids, MapSet.put(socket.assigns.loaded_ids, item.id))
        |> maybe_update_panel(item)
        |> stream_insert(:links, item)
        |> put_flash(:info, message)

      {:ok, nil} ->
        put_flash(socket, :error, "This link is no longer available.")

      {:error, error} ->
        log_failure("reload feed item", error)
        put_flash(socket, :error, "Could not refresh this link. Please reload the page.")
    end
  end

  defp refresh_item(socket, user, link_id) do
    case Feed.item(user, link_id, socket.assigns.sort) do
      {:ok, %FeedItem{} = item} ->
        socket
        |> assign(:loaded_ids, MapSet.put(socket.assigns.loaded_ids, item.id))
        |> maybe_update_panel(item)
        |> stream_insert(:links, item)

      {:ok, nil} ->
        socket

      {:error, error} ->
        log_failure("refresh feed item", error)
        socket
    end
  end

  defp maybe_update_panel(socket, %FeedItem{} = item) do
    case socket.assigns.panel_item do
      %FeedItem{id: id} when id == item.id ->
        socket
        |> assign(:panel_item, item)
        |> assign(
          :panel_in_list?,
          MapSet.member?(socket.assigns.loaded_ids, item.id)
        )
        |> assign_panel_editor(item)

      _other ->
        socket
    end
  end

  defp close_editor(socket, nil) do
    socket
    |> assign(:editing_link_id, nil)
    |> assign(:edit_form, nil)
    |> assign(:personal_save_state, :idle)
  end

  defp close_editor(socket, user) do
    link_id = socket.assigns.editing_link_id

    socket
    |> assign(:editing_link_id, nil)
    |> assign(:edit_form, nil)
    |> assign(:personal_save_state, :idle)
    |> then(fn socket -> if link_id, do: refresh_item(socket, user, link_id), else: socket end)
  end

  defp close_editor_if(socket, link_id) do
    if socket.assigns.editing_link_id == link_id do
      socket
      |> assign(:editing_link_id, nil)
      |> assign(:edit_form, nil)
      |> assign(:personal_save_state, :idle)
    else
      socket
    end
  end

  defp personal_form(%UserLink{} = user_link) do
    to_form(
      %{
        "title" => user_link.title || "",
        "note" => user_link.personal_note || ""
      },
      as: :personal
    )
  end

  defp personal_form(%FeedItem{} = item) do
    to_form(
      %{
        "title" => item.my_title || "",
        "note" => item.my_note || ""
      },
      as: :personal
    )
  end

  defp assign_panel_editor(socket, %FeedItem{collected?: true} = item)
       when not is_nil(socket.assigns.current_user) do
    socket
    |> assign(:editing_link_id, item.id)
    |> assign(:edit_form, personal_form(item))
  end

  defp assign_panel_editor(socket, _item) do
    socket
    |> assign(:editing_link_id, nil)
    |> assign(:edit_form, nil)
  end

  defp panel_shared_title(
         %{assigns: %{panel_item: %FeedItem{id: id, link: %{title: title}}}},
         link_id
       )
       when id == link_id,
       do: title

  defp panel_shared_title(_socket, _link_id), do: nil

  defp private_title(value, shared_title) do
    case blank_to_nil(value) do
      ^shared_title -> nil
      title -> title
    end
  end

  defp blank_to_nil(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp blank_to_nil(_value), do: nil

  defp load_panel(socket, raw_link_id) do
    case cast_uuid(raw_link_id) do
      {:ok, link_id} ->
        case Feed.item(socket.assigns.current_user, link_id, socket.assigns.sort) do
          {:ok, %FeedItem{} = item} -> put_panel(socket, item)
          _missing_or_error -> put_panel(socket, nil)
        end

      :error ->
        put_panel(socket, nil)
    end
  end

  defp put_panel(socket, item) do
    previous = socket.assigns.panel_item
    in_list? = not is_nil(item) and MapSet.member?(socket.assigns.loaded_ids, item.id)

    socket =
      socket
      |> assign(:panel_item, item)
      |> assign(:panel_in_list?, in_list?)
      |> assign(:personal_save_state, :idle)
      |> assign(:tag_name, "")
      |> assign_panel_editor(item)
      |> restream_item(previous)

    if in_list?, do: restream_item(socket, item), else: socket
  end

  defp refresh_panel_visibility(socket) do
    case socket.assigns.panel_item do
      nil ->
        assign(socket, :panel_in_list?, false)

      %FeedItem{} = item ->
        in_list? = MapSet.member?(socket.assigns.loaded_ids, item.id)

        socket
        |> assign(:panel_in_list?, in_list?)
        |> restream_item(item)
    end
  end

  defp refresh_panel(socket, user, link_id) do
    case socket.assigns.panel_item do
      %FeedItem{id: id} when id == link_id ->
        case Feed.item(user, link_id, socket.assigns.sort) do
          {:ok, %FeedItem{} = item} ->
            socket
            |> assign(:panel_item, item)
            |> assign(:panel_in_list?, MapSet.member?(socket.assigns.loaded_ids, item.id))
            |> assign_panel_editor(item)

          _missing_or_error ->
            socket
            |> assign(:panel_item, nil)
            |> assign(:panel_in_list?, false)
            |> assign_panel_editor(nil)
        end

      _other ->
        socket
    end
  end

  defp restream_item(socket, %FeedItem{} = item) do
    if MapSet.member?(socket.assigns.loaded_ids, item.id) do
      stream_insert(socket, :links, item)
    else
      socket
    end
  end

  defp restream_item(socket, _item), do: socket

  defp cast_uuid(nil), do: :error

  defp cast_uuid(value) do
    case Ecto.UUID.cast(value) do
      {:ok, id} -> {:ok, id}
      :error -> :error
    end
  end

  defp log_failure(action, error) do
    Logger.error("DefaultLive failed to #{action}: #{inspect(error)}")
  end

  defp load_sidebar_summaries(socket) do
    case Sidebar.list(socket.assigns.current_user) do
      {:ok, %{tags: tag_summaries, sites: site_summaries}} ->
        socket
        |> assign(:tag_summaries, tag_summaries)
        |> assign(:tag_load_error?, false)
        |> assign(:site_summaries, site_summaries)
        |> assign(:site_load_error?, false)

      {:error, error} ->
        log_failure("load sidebar summaries", error)

        socket
        |> assign(:tag_load_error?, true)
        |> assign(:site_load_error?, true)
    end
  end

  defp load_pinned_toolbar(%{assigns: %{current_user: nil}} = socket) do
    socket
    |> assign(:pinned_toolbar_items, [])
    |> assign(:pinned_toolbar_more, false)
    |> assign(:pinned_toolbar_error, false)
  end

  defp load_pinned_toolbar(socket) do
    case Feed.page(socket.assigns.current_user, %{scope: :pinned, sort: :pinned}, page_size: 20) do
      {:ok, items, more?} ->
        socket
        |> assign(:pinned_toolbar_items, items)
        |> assign(:pinned_toolbar_more, more?)
        |> assign(:pinned_toolbar_error, false)

      {:error, error} ->
        log_failure("load pinned toolbar", error)

        socket
        |> assign(:pinned_toolbar_items, [])
        |> assign(:pinned_toolbar_more, false)
        |> assign(:pinned_toolbar_error, true)
    end
  end

  defp available_scopes(nil), do: [:all]
  defp available_scopes(_user), do: [:all, :pinned, :collected, :uncollected, :mine]

  defp available_sorts(:collected), do: [:collected, :updated, :submitted]
  defp available_sorts(:pinned), do: [:pinned]
  defp available_sorts(_scope), do: [:updated, :submitted]

  defp scope_path(scope, filters, direction) do
    feed_path(scope, default_sort(scope), filters, direction)
  end

  defp feed_path(scope, sort, filters, direction) do
    case list_params(scope, sort, filters, direction) do
      [] -> ~p"/"
      params -> ~p"/?#{params}"
    end
  end

  defp panel_path(scope, sort, filters, link_id, direction) do
    ~p"/?#{list_params(scope, sort, filters, direction) ++ [link: link_id]}"
  end

  defp list_params(scope, sort, filters, direction) do
    filters = Map.new(filters)

    tag_param =
      case filters[:tags] do
        [] -> nil
        [tag] -> tag
        tags -> tags
      end

    []
    |> maybe_param(:scope, scope != :all, to_string(scope))
    |> maybe_param(:sort, sort != default_sort(scope), to_string(sort))
    |> maybe_param(:direction, direction != :desc, to_string(direction))
    |> maybe_param(:tag, not is_nil(tag_param), tag_param)
    |> maybe_param(:site, not is_nil(filters[:site]), filters[:site])
    |> maybe_param(:q, not is_nil(filters[:q]), filters[:q])
  end

  defp empty_filters, do: %{tags: [], site: nil, q: nil}

  defp put_filter(filters, key, value), do: Map.put(filters, key, value)

  defp toggle_tag_filter(filters, tag) do
    tags =
      if tag_selected?(filters.tags, tag) do
        remove_tag(filters.tags, tag)
      else
        filters.tags ++ [to_string(tag)]
      end

    Map.put(filters, :tags, tags)
  end

  defp remove_tag_filter(filters, tag), do: Map.put(filters, :tags, remove_tag(filters.tags, tag))

  defp remove_tag(tags, tag) do
    Enum.reject(tags, &(String.downcase(&1) == String.downcase(to_string(tag))))
  end

  defp tag_selected?(tags, tag) do
    Enum.any?(tags, &(String.downcase(&1) == String.downcase(to_string(tag))))
  end

  defp toggle_site_filter(filters, host) do
    site =
      if filters.site && String.downcase(filters.site) == String.downcase(host) do
        nil
      else
        host
      end

    Map.put(filters, :site, site)
  end

  defp search_form(q), do: to_form(%{"q" => q || ""}, as: :search)

  defp active_filter_count(filters) do
    length(filters.tags) +
      Enum.count([filters.site, filters.q], fn value -> not is_nil(value) end)
  end

  defp filters_active?(filters), do: active_filter_count(filters) > 0

  defp maybe_param(params, key, true, value), do: params ++ [{key, value}]
  defp maybe_param(params, _key, _false, _value), do: params

  defp default_sort(:collected), do: :collected
  defp default_sort(:pinned), do: :pinned
  defp default_sort(:mine), do: :submitted
  defp default_sort(_scope), do: :updated

  defp page_title(:all), do: "Links"
  defp page_title(:collected), do: "Collected"
  defp page_title(:uncollected), do: "Uncollected links"
  defp page_title(:pinned), do: "Pinned links"
  defp page_title(:mine), do: "My submissions"

  defp scope_label(:all), do: "All links"
  defp scope_label(:collected), do: "Collected"
  defp scope_label(:uncollected), do: "Uncollected"
  defp scope_label(:pinned), do: "Pinned"
  defp scope_label(:mine), do: "Submitted"

  defp sort_label(:updated), do: "Updated"
  defp sort_label(:collected), do: "Collected"
  defp sort_label(:pinned), do: "Pinned"
  defp sort_label(:submitted), do: "Submitted"

  defp empty_title(:all), do: "No public links yet"
  defp empty_title(:collected), do: "No collected links yet"
  defp empty_title(:uncollected), do: "You've collected everything visible"
  defp empty_title(:pinned), do: "No pinned links yet"
  defp empty_title(:mine), do: "You haven't submitted any links yet"

  defp empty_body(:all), do: "The first public link is waiting to be added."

  defp empty_body(:collected),
    do: "Collect something from the feed, or use the extension while you browse."

  defp empty_body(:uncollected), do: "Everything you can see is already in your collection."
  defp empty_body(:pinned), do: "Pin links to keep them in this list."

  defp empty_body(:mine) do
    "Submit a link, or use the extension while you browse."
  end

  defp item_host(%FeedItem{link: %{site: %{host: host}}}) when is_binary(host), do: host

  defp item_host(%FeedItem{link: %{url: url}}) do
    case URI.parse(url) do
      %URI{host: host} when is_binary(host) -> host
      _uri -> url
    end
  end

  defp submitted_date(%DateTime{} = timestamp), do: relative_date(timestamp)
  defp submitted_date(_timestamp), do: ""

  defp relative_date(%DateTime{} = timestamp) do
    seconds = max(DateTime.diff(DateTime.utc_now(), timestamp, :second), 0)

    cond do
      seconds < 60 -> "just now"
      seconds < 3_600 -> "#{div(seconds, 60)}m ago"
      seconds < 86_400 -> "#{div(seconds, 3_600)}h ago"
      seconds < 604_800 -> "#{div(seconds, 86_400)}d ago"
      seconds < 2_592_000 -> "#{div(seconds, 604_800)}w ago"
      seconds < 31_536_000 -> "#{div(seconds, 2_592_000)}mo ago"
      true -> "#{div(seconds, 31_536_000)}y ago"
    end
  end

  defp panel_date(%DateTime{} = timestamp) do
    Calendar.strftime(timestamp, "%Y-%m-%d %H:%M")
  end

  defp panel_date(_timestamp), do: ""

  defp collected_date(%DateTime{} = timestamp) do
    relative_date(timestamp)
  end

  defp collected_date(_timestamp), do: ""

  defp submitter_short_id(id) when is_binary(id), do: String.slice(id, 0, 6)
  defp submitter_short_id(_id), do: ""

  defp can_edit_tags?(_link, nil), do: false
  defp can_edit_tags?(link, user), do: Ash.can?({link, :set_tags}, user)

  defp can_delete?(_link, nil), do: false
  defp can_delete?(link, user), do: Ash.can?({link, :delete}, user)

  defp panel_open?(%FeedItem{id: id}, %FeedItem{id: id}), do: true
  defp panel_open?(_panel_item, _item), do: false

  defp personal_save_label(:saving), do: "Saving..."
  defp personal_save_label(:saved), do: "Saved"
  defp personal_save_label(:error), do: "Could not save changes"
  defp personal_save_label(_state), do: "Edits save automatically"

  attr :item, :any, required: true
  attr :edit_form, :any, required: true
  attr :save_state, :atom, default: :idle

  defp personal_editor(assigns) do
    note = Phoenix.HTML.Form.input_value(assigns.edit_form, :note) || ""
    assigns = assign(assigns, :note_length, String.length(note))

    ~H"""
    <.form
      for={@edit_form}
      id={"personal-form-#{@item.id}"}
      phx-change="save-personal"
      phx-submit="save-personal"
      class="w-full space-y-1"
    >
      <input type="hidden" name="link_id" value={@item.id} />

      <.input
        id={"personal-note-#{@item.id}"}
        field={@edit_form[:note]}
        type="textarea"
        label="Personal note"
        rows="3"
        class="w-full resize-y rounded-xl border border-slate-200 bg-white px-3 py-2 text-sm leading-6 text-slate-900 transition focus:border-indigo-400 focus:ring-2 focus:ring-indigo-100"
        maxlength="2000"
        phx-debounce="500"
        phx-blur="save-personal-field"
        phx-value-id={@item.id}
        phx-value-field="note"
      />
      <div class="flex w-full items-center justify-between gap-3 text-xs text-slate-500">
        <p id={"personal-save-status-#{@item.id}"} role="status">
          {personal_save_label(@save_state)}
        </p>
        <p id={"personal-note-count-#{@item.id}"} aria-live="polite">
          {@note_length} / 2000
        </p>
      </div>

      <.input
        id={"personal-title-#{@item.id}"}
        field={@edit_form[:title]}
        type="text"
        placeholder="Add your private title (optional)"
        class="w-full rounded-lg border border-slate-200 bg-white px-3 py-2 text-sm leading-6 text-slate-900 shadow-sm transition placeholder:text-slate-400 focus:border-indigo-400 focus:ring-2 focus:ring-indigo-100"
        maxlength="300"
        autocomplete="off"
        phx-debounce="500"
        phx-blur="save-personal-field"
        phx-value-id={@item.id}
        phx-value-field="title"
      />
    </.form>
    """
  end

  attr :item_id, :string, required: true
  attr :tag_name, :string, default: ""

  defp tag_editor(assigns) do
    assigns =
      assign_new(assigns, :tag_form, fn ->
        to_form(%{"tag_name" => assigns.tag_name}, as: :tag)
      end)

    ~H"""
    <.form
      for={@tag_form}
      id={"add-tag-form-#{@item_id}"}
      phx-submit="add-tag"
      class="flex items-center gap-2"
    >
      <input type="hidden" name="link_id" value={@item_id} />
      <.input
        id={"add-tag-input-#{@item_id}"}
        field={@tag_form[:tag_name]}
        type="text"
        aria-label="Add a tag"
        placeholder="Add tag"
        maxlength="50"
        class="w-32 rounded-lg border border-slate-200 bg-white px-3 py-1.5 text-xs text-slate-900 transition focus:border-indigo-400 focus:ring-2 focus:ring-indigo-100"
      />
      <button
        id={"add-tag-button-#{@item_id}"}
        type="submit"
        class="inline-flex size-8 shrink-0 items-center justify-center rounded-lg border border-slate-200 text-slate-600 transition hover:border-indigo-200 hover:bg-indigo-50 hover:text-indigo-700"
        aria-label="Add tag"
        title="Add tag"
      >
        <.icon name="hero-plus" class="size-4" />
      </button>
    </.form>
    """
  end

  attr :item, :any, required: true
  attr :in_list?, :boolean, default: true
  attr :current_user, :any, default: nil
  attr :scope, :atom, required: true
  attr :sort, :atom, required: true
  attr :direction, :atom, default: :desc
  attr :filters, :map, required: true
  attr :variant, :atom, required: true
  attr :editing_link_id, :any, default: nil
  attr :edit_form, :any, default: nil
  attr :personal_save_state, :atom, default: :idle
  attr :tag_name, :string, default: ""

  def feed_panel(assigns) do
    ~H"""
    <div
      id="feed-panel"
      class={
        if(@in_list?,
          do: "mt-1",
          else: "rounded-2xl border border-slate-200/80 bg-white p-5 shadow-sm"
        )
      }
    >
      <div :if={@in_list? == false} class="flex items-start justify-between gap-3">
        <div class="min-w-0">
          <h2
            :if={not (@editing_link_id == @item.id and not is_nil(@edit_form))}
            class="text-lg font-semibold leading-6 text-slate-950"
          >
            {@item.display_title}
          </h2>
          <div
            :if={@in_list? == false or @item.mine?}
            class="mt-1 flex flex-wrap items-center gap-2 text-xs text-slate-500"
          >
            <span
              :if={@in_list? == false and @item.private?}
              class="rounded-full bg-slate-100 px-2 py-0.5 font-semibold text-slate-600"
            >
              Private
            </span>
            <span
              :if={@item.mine?}
              class="rounded-full bg-indigo-50 px-2 py-0.5 font-semibold text-indigo-700"
            >
              You submitted this
            </span>
          </div>
        </div>
      </div>

      <p
        :if={@in_list? == false}
        id={"feed-panel-out-of-list-#{@variant}"}
        class="mt-3 rounded-xl bg-amber-50 px-3 py-2 text-xs leading-5 text-amber-900"
      >
        This link is not in the currently loaded list.
      </p>

      <section class={if(@in_list?, do: "", else: "mt-4")} aria-label="Link details">
        <div class="space-y-4">
          <div id="feed-panel-url" class="flex flex-wrap items-center gap-2">
            <a
              href={@item.link.url}
              target="_blank"
              rel="noopener noreferrer"
              class="group break-all text-indigo-700 transition hover:underline"
            >
              {@item.link.url}
              <.icon
                name="hero-arrow-top-right-on-square"
                class="ml-1 inline-block size-4 align-text-top text-slate-400 transition group-hover:text-indigo-700"
              />
            </a>
            <button
              id={"feed-panel-copy-#{@variant}"}
              type="button"
              phx-hook=".CopyLink"
              data-url={@item.link.url}
              aria-label="Copy link"
              title="Copy link"
              class="inline-flex size-9 shrink-0 items-center justify-center rounded-lg border border-slate-200 text-slate-600 transition hover:bg-slate-50"
            >
              <.icon name="hero-clipboard-document" class="size-4" />
            </button>
          </div>

          <div id="feed-panel-meta" class="flex flex-wrap items-center gap-x-5 gap-y-2 text-sm">
            <.link
              patch={
                feed_path(
                  @scope,
                  @sort,
                  put_filter(@filters, :site, item_host(@item)),
                  @direction
                )
              }
              aria-label={"Filter by site #{item_host(@item)}"}
              class="text-slate-700 transition hover:text-indigo-700 hover:underline"
            >
              {item_host(@item)}
            </.link>
            <span class="text-slate-500">
              submitted about
              <time
                datetime={DateTime.to_iso8601(@item.link.inserted_at)}
                class="ml-1 text-slate-700"
              >
                {submitted_date(@item.link.inserted_at)} ({panel_date(@item.link.inserted_at)})
              </time>
            </span>
            <span :if={@item.link.submitter_id} class="text-slate-500">
              by {submitter_short_id(@item.link.submitter_id)}
            </span>
            <time
              :if={@item.my_collected_at}
              id="feed-panel-collected"
              datetime={DateTime.to_iso8601(@item.my_collected_at)}
              class="text-emerald-700"
            >
              collected about {collected_date(@item.my_collected_at)} ({panel_date(
                @item.my_collected_at
              )})
            </time>
          </div>

          <div
            id="feed-panel-tags"
            role="group"
            aria-label="Tags"
            class="flex flex-wrap items-center gap-2"
          >
            <span
              :for={tag <- @item.link.tags}
              id={"feed-panel-tag-#{tag.id}"}
              class="inline-flex items-center gap-2"
            >
              <.link
                patch={
                  panel_path(
                    @scope,
                    @sort,
                    toggle_tag_filter(@filters, tag.name),
                    @item.id,
                    @direction
                  )
                }
                title={
                  if(tag_selected?(@filters.tags, tag.name),
                    do: "Remove tag filter #{tag.name}",
                    else: "Filter by tag #{tag.name}"
                  )
                }
                aria-label={
                  if(tag_selected?(@filters.tags, tag.name),
                    do: "Remove tag filter #{tag.name}",
                    else: "Filter by tag #{tag.name}"
                  )
                }
                aria-current={if(tag_selected?(@filters.tags, tag.name), do: "true", else: nil)}
                data-selected={to_string(tag_selected?(@filters.tags, tag.name))}
                class={[
                  "rounded-full px-2.5 py-1 text-[11px] font-medium transition",
                  if(tag_selected?(@filters.tags, tag.name),
                    do: "bg-indigo-100 text-indigo-800 ring-1 ring-inset ring-indigo-200",
                    else: "bg-slate-100 text-slate-600 hover:bg-indigo-50 hover:text-indigo-700"
                  )
                ]}
              >
                {tag.name}
              </.link>
              <button
                :if={can_edit_tags?(@item.link, @current_user)}
                id={"remove-tag-#{@item.id}-#{tag.id}"}
                type="button"
                phx-click="remove-tag"
                phx-value-link-id={@item.id}
                phx-value-tag-name={tag.name}
                aria-label={"Remove tag #{tag.name} from this link"}
                title={"Remove tag #{tag.name} from this link"}
                class="inline-flex size-7 shrink-0 items-center justify-center rounded-full border border-slate-200 text-slate-500 transition hover:border-rose-200 hover:bg-rose-50 hover:text-rose-700"
              >
                <.icon name="hero-x-mark" class="size-4" />
              </button>
            </span>
            <.tag_editor
              :if={can_edit_tags?(@item.link, @current_user)}
              item_id={@item.id}
              tag_name={@tag_name}
            />
          </div>
        </div>
      </section>

      <section
        :if={@editing_link_id == @item.id and @edit_form}
        class="mt-2 w-full"
      >
        <.personal_editor
          item={@item}
          edit_form={@edit_form}
          save_state={@personal_save_state}
        />
      </section>

      <section :if={@item.link.desc} class="mt-4">
        <h3 class="text-xs font-semibold text-slate-500">Description</h3>
        <p class="mt-1 text-sm leading-6 text-slate-600">{@item.link.desc}</p>
      </section>

      <p :if={@in_list? == false} class="mt-3 text-xs text-slate-500">
        Updated {panel_date(@item.link.updated_at)}
      </p>

      <section :if={@in_list? == false and @editing_link_id != @item.id} class="mt-4">
        <h3 class="text-xs font-semibold uppercase tracking-wide text-slate-400">
          My details
        </h3>
        <%= cond do %>
          <% @item.collected? -> %>
            <p
              :if={is_nil(@item.my_title) and is_nil(@item.my_note)}
              class="mt-2 text-sm text-slate-600"
            >
              No personal title or note yet.
            </p>
          <% @current_user -> %>
            <p class="mt-2 text-sm text-slate-600">
              Collect this link to add a personal note.
            </p>
          <% true -> %>
            <p class="mt-2 text-sm text-slate-600">
              Sign in and collect this link to add a personal note.
            </p>
        <% end %>
      </section>

      <div
        :if={@in_list? == false}
        class="mt-4 flex flex-wrap items-center justify-end gap-2"
      >
        <button
          :if={@current_user}
          id={"feed-panel-pin-toggle-#{@variant}"}
          type="button"
          phx-click={if(@item.pinned?, do: "unpin-link", else: "pin-link")}
          phx-value-id={@item.id}
          aria-pressed={to_string(@item.pinned?)}
          aria-label={if(@item.pinned?, do: "Unpin link", else: "Pin link")}
          title={
            if(@item.pinned?,
              do: "Unpin to remove this link from your Pinned list",
              else: "Pin to keep this link in your Pinned list"
            )
          }
          class={[
            "inline-flex size-9 shrink-0 items-center justify-center rounded-lg border transition",
            if(@item.pinned?,
              do: "border-indigo-200 bg-indigo-50 text-indigo-700",
              else:
                "border-slate-200 text-slate-600 hover:border-indigo-200 hover:bg-indigo-50 hover:text-indigo-700"
            )
          ]}
        >
          <.icon name="hero-map-pin" class="size-4" />
        </button>
        <button
          :if={@in_list? == false and !@item.collected?}
          id={"feed-panel-collect-#{@variant}"}
          type="button"
          phx-click="collect"
          phx-value-id={@item.id}
          class="rounded-lg bg-indigo-600 px-3 py-1.5 text-xs font-semibold text-white transition hover:bg-indigo-500"
        >
          Collect
        </button>
        <button
          :if={@in_list? == false and @item.collected?}
          id={"feed-panel-uncollect-#{@variant}"}
          type="button"
          phx-click="uncollect"
          phx-value-id={@item.my_user_link_id}
          phx-value-link-id={@item.id}
          class="rounded-lg border border-slate-200 px-3 py-1.5 text-xs font-semibold text-slate-600 transition hover:border-rose-200 hover:bg-rose-50 hover:text-rose-700"
        >
          Uncollect
        </button>
        <button
          id={"feed-panel-close-#{@variant}"}
          type="button"
          phx-click="close-panel"
          aria-label="Collapse details"
          title="Collapse details"
          class="inline-flex size-9 items-center justify-center rounded-lg border border-slate-200 text-slate-600 transition hover:border-indigo-200 hover:bg-indigo-50 hover:text-indigo-700"
        >
          <.icon name="hero-chevron-up" class="size-4" />
        </button>
      </div>
    </div>
    """
  end

  attr :keys, :string, required: true
  attr :description, :string, required: true
  attr :id, :string, default: nil

  defp shortcut_item(assigns) do
    ~H"""
    <div class="flex min-h-16 items-center gap-4 rounded-2xl border border-slate-200 bg-slate-50/70 px-4 py-3">
      <dt class="shrink-0">
        <kbd
          id={@id}
          class="inline-flex min-h-9 min-w-9 items-center justify-center rounded-lg border border-slate-200 bg-white px-2 font-mono text-sm font-semibold text-slate-800 shadow-sm"
        >
          {@keys}
        </kbd>
      </dt>
      <dd class="text-sm leading-6 text-slate-700 sm:text-base">{@description}</dd>
    </div>
    """
  end

  @impl true
  def render(assigns) do
    ~H"""
    <Layouts.app
      flash={@flash}
      current_user={@current_user}
      pinned_links={@pinned_toolbar_items}
      pinned_links_more={@pinned_toolbar_more}
      pinned_links_error={@pinned_toolbar_error}
    >
      <section class="pb-10 pt-3 sm:pb-12 sm:pt-4">
        <div class="grid items-start gap-6 lg:grid-cols-[minmax(0,1fr)_18rem]">
          <div class="min-w-0">
            <div
              id="home-toolbar"
              class="sticky top-[7.5rem] z-30 border-b border-slate-200/70 bg-white/95 pb-3 pt-1 backdrop-blur sm:top-[4.625rem]"
            >
              <div class="flex flex-col gap-3 sm:flex-row sm:items-center sm:justify-between">
                <nav id="home-scopes" class="flex flex-wrap items-center gap-2">
                  <.link
                    :for={scope <- available_scopes(@current_user)}
                    id={"home-scope-#{scope}"}
                    patch={scope_path(scope, @filters, @direction)}
                    aria-current={@scope == scope && "page"}
                    class={[
                      "rounded-full px-4 py-2 text-sm font-semibold transition",
                      if(@scope == scope,
                        do: "bg-slate-950 text-white",
                        else: "text-slate-600 hover:bg-slate-100 hover:text-slate-950"
                      )
                    ]}
                  >
                    {scope_label(scope)}
                  </.link>
                </nav>

                <nav id="home-sorts" class="flex flex-wrap items-center gap-1">
                  <span class="px-1 text-xs font-medium uppercase tracking-wide text-slate-400">
                    Sort
                  </span>
                  <.link
                    :for={sort <- available_sorts(@scope)}
                    id={"home-sort-#{sort}"}
                    patch={feed_path(@scope, sort, @filters, @direction)}
                    aria-current={@sort == sort && "page"}
                    class={[
                      "rounded-lg px-2.5 py-1.5 text-xs font-semibold transition",
                      if(@sort == sort,
                        do: "bg-slate-100 text-slate-950",
                        else: "text-slate-500 hover:bg-slate-50 hover:text-slate-800"
                      )
                    ]}
                  >
                    {sort_label(sort)}
                  </.link>
                  <.link
                    id="home-sort-direction"
                    patch={
                      feed_path(
                        @scope,
                        @sort,
                        @filters,
                        if(@direction == :desc, do: :asc, else: :desc)
                      )
                    }
                    aria-label={
                      if(@direction == :desc, do: "Sort ascending", else: "Sort descending")
                    }
                    title={if(@direction == :desc, do: "Sort ascending", else: "Sort descending")}
                    class="inline-flex size-8 items-center justify-center rounded-lg border border-slate-200 bg-white text-slate-600 transition hover:border-indigo-200 hover:bg-indigo-50 hover:text-indigo-700"
                  >
                    <.icon
                      name={if(@direction == :desc, do: "hero-arrow-down", else: "hero-arrow-up")}
                      class="size-4"
                    />
                  </.link>
                  <span class="group relative ml-2 inline-flex">
                    <button
                      id="feed-keys-help-button"
                      type="button"
                      aria-label="Keyboard shortcuts (press h or ?)"
                      aria-describedby="feed-keys-help-tooltip"
                      class="inline-flex size-9 shrink-0 items-center justify-center rounded-lg border border-slate-200 bg-white text-slate-600 transition hover:border-slate-300 hover:bg-slate-50 hover:text-indigo-700 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-indigo-400"
                    >
                      <span aria-hidden="true" class="text-2xl leading-none">⌨︎</span>
                    </button>
                    <span
                      id="feed-keys-help-tooltip"
                      role="tooltip"
                      class="pointer-events-none absolute right-0 top-full z-50 mt-2 w-max rounded-md bg-slate-950 px-3 py-2 text-xs font-medium text-white opacity-0 shadow-lg transition-opacity duration-100 group-hover:opacity-100 group-focus-within:opacity-100"
                    >
                      Open keyboard shortcuts (press h or ?)
                    </span>
                  </span>
                </nav>
              </div>

              <div class="mt-3 flex flex-col items-start gap-2">
                <.form
                  for={@search_form}
                  id="home-search"
                  phx-submit="search"
                  phx-change="search-change"
                  class="w-full max-w-full sm:w-[38rem] sm:flex-none"
                >
                  <div class="flex w-full min-w-0 items-center [&_.fieldset]:mb-0 [&_.fieldset]:min-w-0 [&_.fieldset]:flex-1">
                    <.input
                      field={@search_form[:q]}
                      type="text"
                      placeholder="Search title, URL or description"
                      aria-label="Search links"
                      phx-debounce="300"
                      class="input h-10 w-full rounded-r-none"
                    />
                    <button
                      id="home-search-submit"
                      type="submit"
                      aria-label="Search"
                      title="Search"
                      class="inline-flex size-10 shrink-0 items-center justify-center rounded-r-lg border border-l-0 border-slate-300 bg-slate-50 text-slate-600 transition hover:bg-indigo-50 hover:text-indigo-700 focus-visible:z-10 focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-indigo-400"
                    >
                      <.icon name="hero-magnifying-glass" class="size-4" />
                    </button>
                  </div>
                </.form>

                <div
                  :if={filters_active?(@filters)}
                  id="home-filters"
                  class="flex max-w-full flex-wrap items-center gap-1.5 text-[11px]"
                >
                  <div
                    :if={@tags != []}
                    id="home-filter-tag"
                    class="inline-flex flex-wrap items-center gap-1.5"
                  >
                    <span
                      :for={{tag, index} <- Enum.with_index(@tags)}
                      id={"home-filter-tag-#{index}"}
                      class="inline-flex items-center gap-1 rounded-full bg-indigo-50 px-2 py-0.5 font-medium text-indigo-700"
                    >
                      tag: {tag}
                      <.link
                        id={"home-clear-tag-#{index}"}
                        patch={
                          feed_path(
                            @scope,
                            @sort,
                            remove_tag_filter(@filters, tag),
                            @direction
                          )
                        }
                        class="text-indigo-500 transition hover:text-indigo-800"
                        aria-label={"Clear tag filter #{tag}"}
                      >
                        ×
                      </.link>
                    </span>
                  </div>
                  <span
                    :if={@site}
                    id="home-filter-site"
                    class="inline-flex items-center gap-1 rounded-full bg-indigo-50 px-2 py-0.5 font-medium text-indigo-700"
                  >
                    site: {@site}
                    <.link
                      id="home-clear-site"
                      patch={feed_path(@scope, @sort, put_filter(@filters, :site, nil), @direction)}
                      class="text-indigo-500 transition hover:text-indigo-800"
                      aria-label="Clear site filter"
                    >
                      ×
                    </.link>
                  </span>
                  <span
                    :if={@q}
                    id="home-filter-q"
                    class="inline-flex items-center gap-1 rounded-full bg-indigo-50 px-2 py-0.5 font-medium text-indigo-700"
                  >
                    “{@q}”
                    <.link
                      id="home-clear-q"
                      patch={feed_path(@scope, @sort, put_filter(@filters, :q, nil), @direction)}
                      class="text-indigo-500 transition hover:text-indigo-800"
                      aria-label="Clear search"
                    >
                      ×
                    </.link>
                  </span>
                  <.link
                    :if={active_filter_count(@filters) > 1}
                    id="home-clear-filters"
                    patch={feed_path(@scope, @sort, empty_filters(), @direction)}
                    class="rounded-full border border-slate-200 px-2 py-0.5 font-semibold text-slate-500 transition hover:bg-slate-50"
                  >
                    Clear all
                  </.link>
                </div>
              </div>
            </div>

            <div>
              <div class="min-w-0">
                <div
                  :if={@load_error?}
                  id="home-load-error"
                  class="mt-4 flex flex-wrap items-center justify-between gap-3 rounded-2xl border border-rose-200 bg-rose-50 px-5 py-4 text-sm text-rose-800"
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

                <div
                  id="home-links"
                  phx-update="stream"
                  phx-hook=".FeedKeys"
                  data-page-size={@page_size}
                  data-feed-page={@page}
                  data-feed-load-error={to_string(@load_error?)}
                  data-auto-load-enabled={
                    to_string(@more? and not @load_error? and @page < @auto_page_limit - 1)
                  }
                  class="mt-3 space-y-1"
                >
                  <div
                    :if={!@load_error?}
                    id="home-empty"
                    class="hidden only:block rounded-2xl border border-dashed border-slate-300 bg-slate-50/70 px-6 py-12 text-center"
                  >
                    <p class="text-base font-semibold text-slate-900">
                      {if filters_active?(@filters),
                        do: "No matching links",
                        else: empty_title(@scope)}
                    </p>
                    <p class="mt-2 text-sm text-slate-600">
                      {if filters_active?(@filters),
                        do: "Try another keyword or clear the filters.",
                        else: empty_body(@scope)}
                    </p>
                    <.link
                      :if={filters_active?(@filters)}
                      id="home-clear-filters-empty"
                      patch={feed_path(@scope, @sort, empty_filters(), @direction)}
                      class="mt-4 inline-flex rounded-lg border border-slate-200 bg-white px-3 py-1.5 text-xs font-semibold text-slate-600 transition hover:bg-slate-50"
                    >
                      Clear filters
                    </.link>
                  </div>

                  <article
                    :for={{dom_id, item} <- @streams.links}
                    id={dom_id}
                    tabindex="-1"
                    data-link-id={item.id}
                    data-link-url={item.link.url}
                    data-collected={to_string(item.collected?)}
                    data-pinned={to_string(item.pinned?)}
                    data-user-link-id={item.my_user_link_id || ""}
                    data-can-edit-tags={to_string(can_edit_tags?(item.link, @current_user))}
                    data-can-delete={to_string(can_delete?(item.link, @current_user))}
                    class="rounded-xl border border-slate-200/80 bg-white p-1 transition hover:border-indigo-200 hover:bg-indigo-50/40 hover:shadow-md hover:shadow-indigo-950/5 focus:outline-none focus-visible:ring-2 focus-visible:ring-indigo-400 focus-visible:ring-offset-2"
                  >
                    <div class="flex min-w-0 items-center gap-2">
                      <div
                        id={"link-title-row-#{item.id}"}
                        class="flex min-w-0 flex-1 items-center gap-1.5"
                      >
                        <span
                          id={"link-number-#{item.id}"}
                          data-feed-number
                          class="mt-0.5 shrink-0 rounded-md bg-slate-100 px-1.5 py-0.5 text-[11px] font-semibold tabular-nums text-slate-500"
                        >
                          {"##{@display_numbers[item.id]}"}
                        </span>
                        <h2 class={[
                          "min-w-0 flex-1 break-words text-[15px] font-semibold leading-5 text-slate-950",
                          not panel_open?(@panel_item, item) && "line-clamp-1"
                        ]}>
                          <a
                            href={item.link.url}
                            target="_blank"
                            rel="noopener noreferrer"
                            title={item.display_title}
                            class="group transition hover:text-indigo-700"
                          >
                            {item.display_title}
                            <.icon
                              name="hero-arrow-top-right-on-square"
                              class="ml-1 inline-block size-4 align-text-top text-slate-400 transition group-hover:text-indigo-700"
                            />
                          </a>
                        </h2>
                        <button
                          id={"copy-link-#{item.id}"}
                          type="button"
                          phx-hook=".CopyLink"
                          data-url={item.link.url}
                          aria-label="Copy link"
                          title="Copy link"
                          class="inline-flex size-6 shrink-0 items-center justify-center rounded-md border border-slate-200 text-slate-600 transition hover:bg-slate-50"
                        >
                          <.icon name="hero-clipboard-document" class="size-4" />
                        </button>
                      </div>
                      <div
                        id={"link-actions-#{item.id}"}
                        class="flex shrink-0 items-center gap-1.5"
                      >
                        <button
                          :if={@current_user}
                          id={"pin-toggle-#{item.id}"}
                          type="button"
                          phx-click={if(item.pinned?, do: "unpin-link", else: "pin-link")}
                          phx-value-id={item.id}
                          aria-pressed={to_string(item.pinned?)}
                          aria-label={if(item.pinned?, do: "Unpin link", else: "Pin link")}
                          title={
                            if(item.pinned?,
                              do: "Unpin to remove this link from your Pinned list",
                              else: "Pin to keep this link in your Pinned list"
                            )
                          }
                          class={[
                            "inline-flex size-6 shrink-0 items-center justify-center rounded-md border transition",
                            if(item.pinned?,
                              do: "border-indigo-200 bg-indigo-50 text-indigo-700",
                              else:
                                "border-slate-200 text-slate-600 hover:border-indigo-200 hover:bg-indigo-50 hover:text-indigo-700"
                            )
                          ]}
                        >
                          <.icon name="hero-map-pin" class="size-4" />
                        </button>
                        <button
                          :if={!item.collected?}
                          id={"collect-#{item.id}"}
                          type="button"
                          phx-click="collect"
                          phx-value-id={item.id}
                          aria-label="Collect link"
                          title="Collect"
                          class="inline-flex size-6 shrink-0 items-center justify-center rounded-md bg-slate-950 text-white transition hover:bg-indigo-700"
                        >
                          <.icon name="hero-bookmark" class="size-4" />
                        </button>
                        <button
                          :if={item.collected?}
                          id={"uncollect-#{item.my_user_link_id}"}
                          type="button"
                          phx-click="uncollect"
                          phx-value-id={item.my_user_link_id}
                          phx-value-link-id={item.id}
                          aria-label="Uncollect link"
                          title="Uncollect"
                          class="inline-flex size-6 shrink-0 items-center justify-center rounded-md border border-slate-200 text-slate-600 transition hover:border-rose-200 hover:bg-rose-50 hover:text-rose-700"
                        >
                          <.icon name="hero-bookmark-slash" class="size-4" />
                        </button>
                        <button
                          :if={can_delete?(item.link, @current_user)}
                          id={"delete-link-#{item.id}"}
                          type="button"
                          phx-click="delete-link"
                          phx-value-id={item.id}
                          aria-label="Delete link"
                          title="Delete this link permanently"
                          class="inline-flex size-6 shrink-0 items-center justify-center rounded-md border border-slate-200 text-slate-600 transition hover:border-rose-200 hover:bg-rose-50 hover:text-rose-700"
                        >
                          <.icon name="hero-trash" class="size-4" />
                        </button>
                        <button
                          id={"details-#{item.id}"}
                          type="button"
                          phx-click="open-panel"
                          phx-value-id={item.id}
                          aria-expanded={
                            to_string(not is_nil(@panel_item) and @panel_item.id == item.id)
                          }
                          aria-controls="feed-panel"
                          aria-label={
                            if(@panel_item && @panel_item.id == item.id,
                              do: "Collapse details",
                              else: "Expand details"
                            )
                          }
                          title={
                            if(@panel_item && @panel_item.id == item.id,
                              do: "Collapse details",
                              else: "Expand details"
                            )
                          }
                          class="inline-flex size-6 shrink-0 items-center justify-center rounded-md border border-slate-200 text-slate-600 transition hover:border-indigo-200 hover:bg-indigo-50 hover:text-indigo-700"
                        >
                          <.icon
                            name={
                              if(@panel_item && @panel_item.id == item.id,
                                do: "hero-chevron-up",
                                else: "hero-chevron-down"
                              )
                            }
                            class="size-4"
                          />
                        </button>
                      </div>
                    </div>

                    <div
                      :if={@panel_item && @panel_item.id == item.id}
                      class={if(@panel_in_list?, do: "", else: "mt-4")}
                    >
                      <.feed_panel
                        item={@panel_item}
                        in_list?={@panel_in_list?}
                        current_user={@current_user}
                        scope={@scope}
                        sort={@sort}
                        direction={@direction}
                        filters={@filters}
                        variant={:inline}
                        editing_link_id={@editing_link_id}
                        edit_form={@edit_form}
                        personal_save_state={@personal_save_state}
                        tag_name={@tag_name}
                      />
                    </div>

                    <div
                      :if={!panel_open?(@panel_item, item)}
                      class="mt-0.5 flex flex-wrap items-center gap-x-2 gap-y-0.5 text-[11px] leading-4 text-slate-500"
                    >
                      <div id={"compact-meta-#{item.id}"} class="contents">
                        <.link
                          patch={
                            feed_path(
                              @scope,
                              @sort,
                              put_filter(@filters, :site, item_host(item)),
                              @direction
                            )
                          }
                          class="truncate transition hover:text-indigo-700 hover:underline"
                        >
                          {item_host(item)}
                        </.link>
                        <span class="text-slate-500">
                          submitted about
                          <time
                            id={"submitted-at-#{item.id}"}
                            datetime={DateTime.to_iso8601(item.link.inserted_at)}
                            class="ml-1 text-slate-700"
                          >
                            {submitted_date(item.link.inserted_at)}
                          </time>
                        </span>
                        <span :if={item.link.submitter_id} class="text-slate-500">
                          by {submitter_short_id(item.link.submitter_id)}
                        </span>
                        <time
                          :if={item.my_collected_at}
                          id={"compact-collected-#{item.id}"}
                          datetime={DateTime.to_iso8601(item.my_collected_at)}
                          class="text-emerald-700"
                        >
                          collected about {collected_date(item.my_collected_at)}
                        </time>
                        <span
                          :if={item.pinned?}
                          id={"compact-pinned-#{item.id}"}
                          class="font-semibold text-indigo-700"
                        >
                          Pinned
                        </span>
                        <span
                          :if={item.private?}
                          class="rounded-full bg-slate-100 px-2 py-0.5 font-semibold text-slate-600"
                        >
                          Private
                        </span>
                      </div>

                      <div id={"compact-tags-#{item.id}"} class="contents">
                        <span
                          :for={tag <- item.link.tags}
                          class="inline-flex items-center gap-1"
                        >
                          <.link
                            id={"tag-#{item.id}-#{tag.id}"}
                            patch={
                              feed_path(
                                @scope,
                                @sort,
                                toggle_tag_filter(@filters, tag.name),
                                @direction
                              )
                            }
                            title={
                              if(tag_selected?(@tags, tag.name),
                                do: "Remove tag filter #{tag.name}",
                                else: "Filter by tag #{tag.name}"
                              )
                            }
                            aria-label={
                              if(tag_selected?(@tags, tag.name),
                                do: "Remove tag filter #{tag.name}",
                                else: "Filter by tag #{tag.name}"
                              )
                            }
                            aria-current={if(tag_selected?(@tags, tag.name), do: "true", else: nil)}
                            data-selected={to_string(tag_selected?(@tags, tag.name))}
                            class={[
                              "inline-flex items-center rounded-md border px-1.5 py-0.5 text-[11px] font-semibold leading-4 transition",
                              if(tag_selected?(@tags, tag.name),
                                do:
                                  "border-indigo-600 bg-indigo-600 text-white shadow-sm hover:bg-indigo-700",
                                else:
                                  "border-indigo-200 bg-indigo-50 text-indigo-700 hover:border-indigo-300 hover:bg-indigo-100"
                              )
                            ]}
                          >
                            {tag.name}
                          </.link>
                        </span>
                        <.tag_editor
                          :if={can_edit_tags?(item.link, @current_user)}
                          item_id={item.id}
                          tag_name={@tag_name}
                        />
                      </div>
                    </div>

                    <div
                      :if={!panel_open?(@panel_item, item) and (item.my_note || item.link.desc)}
                      class="mt-1 flex min-w-0 items-center gap-2 text-xs leading-4 text-slate-600"
                    >
                      <p
                        :if={item.my_note}
                        id={"compact-note-#{item.id}"}
                        class="min-w-0 flex-1 line-clamp-1 rounded-r-lg border-l-2 border-slate-200 bg-slate-50 px-2 py-0.5"
                        title={item.my_note}
                      >
                        {item.my_note}
                      </p>

                      <p
                        :if={item.link.desc}
                        class="min-w-0 flex-1 line-clamp-1"
                        title={item.link.desc}
                      >
                        {item.link.desc}
                      </p>
                    </div>
                  </article>
                </div>

                <div
                  id="home-feed-loading"
                  phx-update="ignore"
                  class="fixed inset-x-4 bottom-4 z-40 mx-auto hidden max-w-md items-center justify-center gap-3 rounded-xl border border-indigo-200 bg-indigo-50 px-5 py-4 text-sm font-medium text-indigo-800 shadow-lg shadow-indigo-950/15 sm:bottom-6"
                  role="status"
                  aria-live="polite"
                >
                  <span class="size-5 animate-spin rounded-full border-2 border-indigo-300 border-t-indigo-700"></span>
                  Loading more links…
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

                <p
                  :if={MapSet.size(@loaded_ids) > 0 and not @more? and not @load_error?}
                  id="home-feed-end"
                  role="status"
                  aria-live="polite"
                  class="mt-8 rounded-xl border border-slate-200 bg-slate-50 px-4 py-3 text-center text-sm text-slate-500"
                >
                  You have reached the end of the feed.
                </p>

                <%!-- The selected link may not be in the loaded stream, so there is no row to expand under. --%>
                <div :if={@panel_item && !@panel_in_list?} class="mt-4">
                  <.feed_panel
                    item={@panel_item}
                    in_list?={@panel_in_list?}
                    current_user={@current_user}
                    scope={@scope}
                    sort={@sort}
                    direction={@direction}
                    filters={@filters}
                    variant={:inline}
                    editing_link_id={@editing_link_id}
                    edit_form={@edit_form}
                    personal_save_state={@personal_save_state}
                    tag_name={@tag_name}
                  />
                </div>
              </div>
            </div>
          </div>

          <aside
            id="home-sidebar"
            class="mt-6 space-y-3 lg:sticky lg:top-[4.625rem] lg:mt-0"
            aria-label="Browse links"
          >
            <section
              id="home-tags"
              phx-hook=".SidebarScrollbar"
              class="rounded-2xl border border-slate-200/80 bg-white p-5"
              aria-labelledby="home-tags-title"
            >
              <div class="flex items-center justify-between gap-3">
                <h2
                  id="home-tags-title"
                  class="flex items-center gap-2 text-sm font-semibold text-slate-950"
                >
                  Tags
                  <span
                    id="home-tags-count"
                    class="rounded-full bg-slate-100 px-2 py-0.5 text-xs font-medium text-slate-500"
                  >
                    {length(@tag_summaries[@tag_tab])}
                  </span>
                </h2>
                <div
                  id="home-tags-tabs"
                  class="inline-flex rounded-lg bg-slate-100 p-1"
                  role="group"
                  aria-label="Tag views"
                >
                  <button
                    id="home-tags-tab-hot"
                    type="button"
                    phx-click="select-tag-tab"
                    phx-value-tab="hot"
                    aria-pressed={to_string(@tag_tab == :hot)}
                    class={[
                      "rounded-md px-2.5 py-1 text-xs font-semibold transition",
                      if(@tag_tab == :hot,
                        do: "bg-white text-slate-950 shadow-sm",
                        else: "text-slate-500 hover:text-slate-800"
                      )
                    ]}
                  >
                    Hot
                  </button>
                  <button
                    id="home-tags-tab-latest"
                    type="button"
                    phx-click="select-tag-tab"
                    phx-value-tab="latest"
                    aria-pressed={to_string(@tag_tab == :latest)}
                    class={[
                      "rounded-md px-2.5 py-1 text-xs font-semibold transition",
                      if(@tag_tab == :latest,
                        do: "bg-white text-slate-950 shadow-sm",
                        else: "text-slate-500 hover:text-slate-800"
                      )
                    ]}
                  >
                    Latest
                  </button>
                </div>
              </div>

              <p :if={@tag_load_error?} id="home-tags-error" class="mt-3 text-sm text-rose-700">
                Could not load tags.
              </p>
              <p
                :if={!@tag_load_error? and @tag_summaries[@tag_tab] == []}
                id="home-tags-empty"
                class="mt-3 text-sm leading-6 text-slate-500"
              >
                No tags yet.
              </p>
              <ul
                :if={!@tag_load_error? and @tag_summaries[@tag_tab] != []}
                id="home-tag-list"
                class="mt-3 space-y-0.5 lg:max-h-[40vh] lg:overflow-y-auto lg:overscroll-contain lg:pr-1"
              >
                <li :for={tag <- @tag_summaries[@tag_tab]} id={"home-tag-#{tag.id}"}>
                  <.link
                    id={"home-tag-link-#{tag.id}"}
                    patch={
                      feed_path(@scope, @sort, toggle_tag_filter(@filters, tag.name), @direction)
                    }
                    aria-label={
                      if(tag_selected?(@tags, tag.name),
                        do: "Remove tag filter #{tag.name}",
                        else: "Filter by tag #{tag.name}"
                      )
                    }
                    aria-description={"#{tag.link_count} links"}
                    aria-current={if(tag_selected?(@tags, tag.name), do: "true", else: nil)}
                    data-selected={to_string(tag_selected?(@tags, tag.name))}
                    class={[
                      "flex w-full items-center justify-between gap-3 rounded-lg px-2.5 py-2 text-sm transition",
                      if(tag_selected?(@tags, tag.name),
                        do: "bg-indigo-50 text-indigo-800",
                        else: "text-slate-700 hover:bg-slate-50 hover:text-indigo-700"
                      )
                    ]}
                  >
                    <span class="min-w-0 truncate font-medium">{tag.name}</span>
                    <span class="shrink-0 rounded-full bg-slate-100 px-2 py-0.5 text-xs text-slate-500">
                      {tag.link_count}
                    </span>
                  </.link>
                </li>
              </ul>
            </section>

            <section
              id="home-popular-sites"
              phx-hook=".SidebarScrollbar"
              class="rounded-2xl border border-slate-200/80 bg-white p-5"
              aria-labelledby="home-popular-sites-title"
            >
              <div class="flex items-center justify-between gap-3">
                <h2
                  id="home-popular-sites-title"
                  class="flex items-center gap-2 text-sm font-semibold text-slate-950"
                >
                  Sites
                  <span
                    id="home-sites-count"
                    class="rounded-full bg-slate-100 px-2 py-0.5 text-xs font-medium text-slate-500"
                  >
                    {length(@site_summaries[@site_tab])}
                  </span>
                </h2>
                <div
                  id="home-sites-tabs"
                  class="inline-flex rounded-lg bg-slate-100 p-1"
                  role="group"
                  aria-label="Site views"
                >
                  <button
                    id="home-sites-tab-hot"
                    type="button"
                    phx-click="select-site-tab"
                    phx-value-tab="hot"
                    aria-pressed={to_string(@site_tab == :hot)}
                    class={[
                      "rounded-md px-2.5 py-1 text-xs font-semibold transition",
                      if(@site_tab == :hot,
                        do: "bg-white text-slate-950 shadow-sm",
                        else: "text-slate-500 hover:text-slate-800"
                      )
                    ]}
                  >
                    Hot
                  </button>
                  <button
                    id="home-sites-tab-latest"
                    type="button"
                    phx-click="select-site-tab"
                    phx-value-tab="latest"
                    aria-pressed={to_string(@site_tab == :latest)}
                    class={[
                      "rounded-md px-2.5 py-1 text-xs font-semibold transition",
                      if(@site_tab == :latest,
                        do: "bg-white text-slate-950 shadow-sm",
                        else: "text-slate-500 hover:text-slate-800"
                      )
                    ]}
                  >
                    Latest
                  </button>
                </div>
              </div>

              <p :if={@site_load_error?} id="home-sites-error" class="mt-3 text-sm text-rose-700">
                Could not load sites.
              </p>
              <p
                :if={!@site_load_error? and @site_summaries[@site_tab] == []}
                id="home-sites-empty"
                class="mt-3 text-sm leading-6 text-slate-500"
              >
                No sites yet.
              </p>
              <ul
                :if={!@site_load_error? and @site_summaries[@site_tab] != []}
                id="home-site-list"
                class="mt-3 space-y-0.5 lg:max-h-[30vh] lg:overflow-y-auto lg:overscroll-contain lg:pr-1"
              >
                <li :for={site <- @site_summaries[@site_tab]} id={"home-site-#{site.id}"}>
                  <.link
                    id={"home-site-link-#{site.id}"}
                    patch={
                      feed_path(@scope, @sort, toggle_site_filter(@filters, site.host), @direction)
                    }
                    aria-label={
                      if(@site == site.host,
                        do: "Clear site filter #{site.host}",
                        else: "Filter by site #{site.host}"
                      )
                    }
                    aria-description={"#{site.link_count} links"}
                    aria-current={if(@site == site.host, do: "true", else: nil)}
                    data-selected={to_string(@site == site.host)}
                    class={[
                      "flex w-full items-center justify-between gap-3 rounded-lg px-2.5 py-2 text-sm transition",
                      if(@site == site.host,
                        do: "bg-indigo-50 text-indigo-800",
                        else: "text-slate-700 hover:bg-slate-50 hover:text-indigo-700"
                      )
                    ]}
                  >
                    <span class="min-w-0 truncate font-medium">{site.host}</span>
                    <span class="shrink-0 rounded-full bg-slate-100 px-2 py-0.5 text-xs text-slate-500">
                      {site.link_count}
                    </span>
                  </.link>
                </li>
              </ul>
            </section>
          </aside>
        </div>

        <div
          id="feed-keys-help"
          class="fixed inset-0 z-50 hidden items-center justify-center bg-slate-950/60 p-4 backdrop-blur-sm sm:p-6"
          role="dialog"
          aria-modal="true"
          aria-labelledby="feed-keys-title"
        >
          <div class="max-h-[calc(100vh-2rem)] w-full max-w-3xl overflow-y-auto rounded-3xl border border-white/50 bg-white p-6 shadow-2xl shadow-slate-950/25 sm:p-8">
            <div class="flex items-center justify-between gap-4">
              <h2
                id="feed-keys-title"
                class="text-2xl font-semibold tracking-tight text-slate-950 sm:text-3xl"
              >
                Keyboard shortcuts
              </h2>
              <button
                id="feed-keys-help-close"
                type="button"
                class="shrink-0 rounded-xl border border-slate-200 px-4 py-2 text-sm font-semibold text-slate-600 transition hover:border-slate-300 hover:bg-slate-50"
              >
                Close
              </button>
            </div>
            <div class="mt-7 space-y-6">
              <section aria-labelledby="feed-keys-navigation">
                <h3 id="feed-keys-navigation" class="text-sm font-semibold text-slate-950">
                  Navigation and selection
                </h3>
                <dl class="mt-3 grid grid-cols-1 gap-3 sm:grid-cols-2">
                  <.shortcut_item
                    id="feed-keys-help-shortcut-jk"
                    keys="j / k"
                    description="Move down with j; up with k"
                  />
                  <.shortcut_item
                    id="feed-keys-help-shortcut-arrows"
                    keys="↑ / ↓"
                    description="Move up / down through links"
                  />
                  <.shortcut_item
                    id="feed-keys-help-shortcut-scopes"
                    keys="← / →"
                    description="Cycle through scopes; wraps around; close the expanded editor first"
                  />
                  <.shortcut_item
                    id="feed-keys-help-shortcut-f"
                    keys="f"
                    description="Highlight the first feed item"
                  />
                  <.shortcut_item
                    id="feed-keys-help-shortcut-n"
                    keys="n"
                    description="Move down one feed page, or select the first item; load more if needed"
                  />
                  <.shortcut_item keys="Enter" description="Open details for the highlighted link" />
                  <.shortcut_item
                    keys="Esc"
                    description="Blur an editor, close details, then clear the highlight"
                  />
                </dl>
              </section>

              <section aria-labelledby="feed-keys-actions">
                <h3 id="feed-keys-actions" class="text-sm font-semibold text-slate-950">
                  Link actions
                </h3>
                <dl class="mt-3 grid grid-cols-1 gap-3 sm:grid-cols-2">
                  <.shortcut_item keys="o" description="Open the original link" />
                  <.shortcut_item
                    id="feed-keys-help-shortcut-c"
                    keys="c"
                    description="Collect the highlighted link"
                  />
                  <.shortcut_item
                    keys="u"
                    description="Request to uncollect the highlighted link"
                  />
                  <.shortcut_item
                    id="feed-keys-help-shortcut-d"
                    keys="d"
                    description="Request to delete the highlighted link when you have permission"
                  />
                </dl>
              </section>

              <section aria-labelledby="feed-keys-editing">
                <h3 id="feed-keys-editing" class="text-sm font-semibold text-slate-950">
                  Editing
                </h3>
                <dl class="mt-3 grid grid-cols-1 gap-3 sm:grid-cols-2">
                  <.shortcut_item
                    keys="i"
                    description="Focus the personal note and move the cursor to its end"
                  />
                  <.shortcut_item
                    keys="t"
                    description="Focus the add-tag field when you can edit tags"
                  />
                </dl>
              </section>

              <section aria-labelledby="feed-keys-search">
                <h3 id="feed-keys-search" class="text-sm font-semibold text-slate-950">
                  Search and help
                </h3>
                <dl class="mt-3 grid grid-cols-1 gap-3 sm:grid-cols-2">
                  <.shortcut_item keys="/" description="Focus search and move the cursor to the end" />
                  <.shortcut_item
                    id="feed-keys-help-shortcut-h"
                    keys="h / ?"
                    description="Show this help"
                  />
                </dl>
              </section>
            </div>
          </div>
        </div>

        <div
          :if={@pending_uncollect}
          id="uncollect-confirmation"
          role="alertdialog"
          aria-modal="true"
          aria-labelledby="uncollect-confirmation-title"
          aria-describedby="uncollect-confirmation-description"
          data-focus-return={"link-#{@pending_uncollect.link_id}"}
          phx-hook=".UncollectDialog"
          class="fixed inset-0 z-[60] flex items-center justify-center bg-slate-950/60 p-4 backdrop-blur-sm"
        >
          <div class="w-full max-w-md rounded-3xl border border-white/50 bg-white p-6 shadow-2xl shadow-slate-950/25">
            <div class="flex items-start gap-4">
              <span class="flex size-11 shrink-0 items-center justify-center rounded-xl bg-rose-50 text-rose-700">
                <.icon name="hero-exclamation-triangle" class="size-5" />
              </span>
              <div>
                <h2
                  id="uncollect-confirmation-title"
                  class="text-lg font-semibold tracking-tight text-slate-950"
                >
                  Remove this from your collection?
                </h2>
                <p
                  id="uncollect-confirmation-description"
                  class="mt-2 text-sm leading-6 text-slate-600"
                >
                  This clears the collection status. Your private title, note, and pin are kept.
                </p>
              </div>
            </div>
            <div class="mt-6 flex flex-wrap justify-end gap-2">
              <button
                id="uncollect-cancel"
                type="button"
                phx-click="cancel-uncollect"
                class="rounded-xl border border-slate-200 px-4 py-2.5 text-sm font-semibold text-slate-700 transition hover:bg-slate-50"
              >
                Keep collection
              </button>
              <button
                id="uncollect-confirm"
                type="button"
                phx-click="confirm-uncollect"
                class="rounded-xl bg-rose-700 px-4 py-2.5 text-sm font-semibold text-white transition hover:bg-rose-800"
              >
                Uncollect
              </button>
            </div>
          </div>
        </div>

        <div
          :if={@pending_delete}
          id="delete-confirmation"
          role="alertdialog"
          aria-modal="true"
          aria-labelledby="delete-confirmation-title"
          aria-describedby="delete-confirmation-description"
          data-focus-return={"link-#{@pending_delete.id}"}
          phx-hook=".DeleteDialog"
          class="fixed inset-0 z-[60] flex items-center justify-center bg-slate-950/60 p-4 backdrop-blur-sm"
        >
          <div class="w-full max-w-md rounded-3xl border border-white/50 bg-white p-6 shadow-2xl shadow-slate-950/25">
            <div class="flex items-start gap-4">
              <span class="flex size-11 shrink-0 items-center justify-center rounded-xl bg-rose-50 text-rose-700">
                <.icon name="hero-exclamation-triangle" class="size-5" />
              </span>
              <div>
                <h2
                  id="delete-confirmation-title"
                  class="text-lg font-semibold tracking-tight text-slate-950"
                >
                  Permanently delete this link?
                </h2>
                <p
                  id="delete-confirmation-description"
                  class="mt-2 text-sm leading-6 text-slate-600"
                >
                  This cannot be undone. Deleting the link removes its collections and tag
                  assignments, but shared tags remain available. Links collected by other users
                  cannot be deleted by the submitter.
                </p>
              </div>
            </div>
            <div class="mt-6 flex flex-wrap justify-end gap-2">
              <button
                id="delete-cancel"
                type="button"
                phx-click="cancel-delete"
                class="rounded-xl border border-slate-200 px-4 py-2.5 text-sm font-semibold text-slate-700 transition hover:bg-slate-50"
              >
                Cancel
              </button>
              <button
                id="delete-confirm"
                type="button"
                phx-click="confirm-delete"
                class="rounded-xl bg-rose-700 px-4 py-2.5 text-sm font-semibold text-white transition hover:bg-rose-800"
              >
                Delete link
              </button>
            </div>
          </div>
        </div>

        <script :type={Phoenix.LiveView.ColocatedHook} name=".SidebarScrollbar">
          export default {
            mounted() {
              this.updateScrollbar = () => {
                const list = this.el.querySelector("ul")
                this.el.dataset.scrollable = String(
                  Boolean(list && list.scrollHeight > list.clientHeight)
                )
              }

              this.updateScrollbar()
              window.addEventListener("resize", this.updateScrollbar)
            },
            updated() {
              this.updateScrollbar()
            },
            destroyed() {
              window.removeEventListener("resize", this.updateScrollbar)
            }
          }
        </script>

        <script :type={Phoenix.LiveView.ColocatedHook} name=".FeedKeys">
          export default {
            mounted() {
              this.activeIndex = -1
              this.activeId = null
              this.helpOpen = false
              this.lastFocus = null
              this.pendingFocus = null
              this.pendingNextIndex = null
              this.pointerPosition = null
              this.onKeydown = (event) => this.handleKeydown(event)
              this.onClick = (event) => this.handleClick(event)
              this.lastScrollY = window.scrollY
              this.loadingMore = false
              this.loadingToken = 0
              this.currentPage = Number(this.el.dataset.feedPage)
              this.handleEvent("feed-select-index", ({index}) => {
                requestAnimationFrame(() => {
                  const rows = this.rows()
                  if (rows.length === 0) return

                  // The deleted row's former slot now contains its next sibling; clamp at the end.
                  this.setActive(Math.min(index, rows.length - 1))
                })
              })
              this.onScroll = () => {
                const scrollY = window.scrollY
                const scrollingDown = scrollY > this.lastScrollY
                this.lastScrollY = scrollY
                if (!scrollingDown || this.loadingMore || this.el.dataset.autoLoadEnabled !== "true") return

                const rows = this.rows()
                const lastRow = rows[rows.length - 1]
                if (lastRow && lastRow.getBoundingClientRect().bottom <= window.innerHeight) {
                  this.loadingMore = true
                  this.showFeedLoading()
                  this.pushEvent("auto-load-more", {})
                }
              }
              this.onMouseMove = (event) => {
                this.pointerPosition = {x: event.clientX, y: event.clientY}
              }
              this.numberRows()
              document.addEventListener("keydown", this.onKeydown)
              document.addEventListener("click", this.onClick)
              document.addEventListener("mousemove", this.onMouseMove)
              window.addEventListener("scroll", this.onScroll, {passive: true})
            },
            destroyed() {
              document.removeEventListener("keydown", this.onKeydown)
              document.removeEventListener("click", this.onClick)
              document.removeEventListener("mousemove", this.onMouseMove)
              window.removeEventListener("scroll", this.onScroll)
            },
            updated() {
              this.numberRows()
              const page = Number(this.el.dataset.feedPage)
              if (page !== this.currentPage || this.el.dataset.feedLoadError === "true") {
                this.currentPage = page
                this.loadingMore = false
                this.finishFeedLoading()
              }
              const rows = this.rows()
              rows.forEach((row) => row.classList.remove("ring-2", "ring-indigo-400", "ring-offset-2"))

              if (this.pendingNextIndex !== null) {
                if (document.getElementById("home-load-error")) {
                  this.pendingNextIndex = null
                } else if (this.pendingNextIndex < rows.length) {
                  const targetIndex = this.pendingNextIndex
                  this.pendingNextIndex = null
                  this.setActive(targetIndex)
                  this.restorePendingFocus()
                  return
                } else if (!document.getElementById("home-load-more")) {
                  this.pendingNextIndex = null
                  if (rows.length > 0) this.setActive(rows.length - 1)
                  document.getElementById("home-feed-end")?.scrollIntoView({block: "nearest"})
                  this.restorePendingFocus()
                  return
                }
              }

              const activeIndex = rows.findIndex((row) => row.dataset.linkId === this.activeId)

              if (activeIndex < 0) {
                this.activeIndex = -1
                this.activeId = null
                this.restorePendingFocus()
                return
              }

              this.activeIndex = activeIndex
              rows[activeIndex].classList.add("ring-2", "ring-indigo-400", "ring-offset-2")
              this.restorePendingFocus()
            },
            rows() {
              return Array.from(this.el.querySelectorAll("[data-link-id]"))
            },
            numberRows() {
              this.rows().forEach((row, index) => {
                const number = row.querySelector("[data-feed-number]")
                if (number) number.textContent = `#${index + 1}`
              })
            },
            showFeedLoading() {
              const loader = document.getElementById("home-feed-loading")
              this.loadingStartedAt = Date.now()
              this.loadingToken += 1
              loader?.classList.remove("hidden")
              loader?.classList.add("flex")
              this.el.setAttribute("aria-busy", "true")
            },
            finishFeedLoading() {
              const token = this.loadingToken
              const hide = () => {
                if (token !== this.loadingToken) return
                const loader = document.getElementById("home-feed-loading")
                loader?.classList.add("hidden")
                loader?.classList.remove("flex")
                this.el.removeAttribute("aria-busy")
              }

              const minimumVisibleMs = 350
              const remainingMs = minimumVisibleMs - (Date.now() - this.loadingStartedAt)
              if (remainingMs > 0) window.setTimeout(hide, remainingMs)
              else hide()
            },
            activeRow() {
              return this.rows()[this.activeIndex]
            },
            scopeLinkAt(direction) {
              const links = Array.from(document.querySelectorAll("#home-scopes a"))
              if (links.length < 2) return null

              const currentIndex = links.findIndex((link) => link.getAttribute("aria-current") === "page")
              if (currentIndex < 0) return null

              return links[(currentIndex + direction + links.length) % links.length]
            },
            focusInput(id, cursorAtEnd = false) {
              const input = document.getElementById(id)
              if (!input) return false
              input.focus()
              if (
                cursorAtEnd &&
                  (input instanceof HTMLTextAreaElement || input instanceof HTMLInputElement)
              ) {
                const end = input.value.length
                input.setSelectionRange(end, end)
              }
              return true
            },
            restorePendingFocus() {
              if (!this.pendingFocus) return
              const panelRow = document.getElementById("feed-panel")?.closest("[data-link-id]")
              if (!panelRow || panelRow.dataset.linkId !== this.pendingFocus) return

              const linkId = this.pendingFocus
              this.pendingFocus = null
              this.focusInput(`personal-note-${linkId}`, true)
            },
            closePanel() {
              if (document.getElementById("feed-panel")) this.pushEvent("close-panel", {})
            },
            visibleTop() {
              const headerBottom = document.querySelector("header")?.getBoundingClientRect().bottom || 0
              const toolbarBottom = document.getElementById("home-toolbar")?.getBoundingClientRect().bottom || 0
              return Math.max(headerBottom, toolbarBottom) + 12
            },
            closestVisibleIndex() {
              const top = this.visibleTop()
              const bottom = window.innerHeight - 12
              const visibleRows = this.rows()
                .map((row, index) => ({row, index, rect: row.getBoundingClientRect()}))
                .filter(({rect}) => rect.bottom > top && rect.top < bottom)

              if (visibleRows.length === 0) return -1

              const pointer = this.pointerPosition
              const pointerY = pointer && pointer.y >= top && pointer.y <= bottom ? pointer.y : top
              const hoveredRow = visibleRows.find(({rect}) =>
                pointer &&
                pointer.y >= top &&
                pointer.y <= bottom &&
                pointer.x >= rect.left &&
                pointer.x <= rect.right &&
                pointer.y >= rect.top &&
                pointer.y <= rect.bottom
              )

              if (hoveredRow) return hoveredRow.index

              return visibleRows.reduce((closest, candidate) => {
                const distance = Math.max(
                  candidate.rect.top - pointerY,
                  pointerY - candidate.rect.bottom,
                  0
                )

                return distance < closest.distance
                  ? {index: candidate.index, distance}
                  : closest
              }, {index: visibleRows[0].index, distance: Infinity}).index
            },
            moveActive(offset) {
              const panelRow = document.getElementById("feed-panel")?.closest("[data-link-id]")
              if (panelRow) {
                this.activeIndex = this.rows().indexOf(panelRow)
              } else if (this.activeIndex < 0) {
                const firstIndex = this.closestVisibleIndex()
                const fallbackIndex = offset > 0 ? 0 : this.rows().length - 1
                this.closePanel()
                this.setActive(firstIndex >= 0 ? firstIndex : fallbackIndex)
                return
              }

              this.closePanel()
              this.setActive(this.activeIndex + offset)
            },
            nextPage() {
              if (this.pendingNextIndex !== null) return

              const rows = this.rows()
              if (rows.length === 0) return

              const panelRow = document.getElementById("feed-panel")?.closest("[data-link-id]")
              const currentIndex = panelRow ? rows.indexOf(panelRow) : this.activeIndex

              if (currentIndex < 0) {
                this.closePanel()
                this.setActive(0)
                return
              }

              const targetIndex = currentIndex + Number(this.el.dataset.pageSize)
              this.closePanel()

              if (targetIndex < rows.length) {
                this.setActive(targetIndex)
                return
              }

              const loadMore = document.getElementById("home-load-more")
              if (loadMore) {
                this.pendingNextIndex = targetIndex
                loadMore.click()
                return
              }

              this.setActive(rows.length - 1)
              document.getElementById("home-feed-end")?.scrollIntoView({block: "nearest"})
            },
            clearActive() {
              const activeRow = this.activeRow()
              this.rows().forEach((row) => row.classList.remove("ring-2", "ring-indigo-400", "ring-offset-2"))
              this.activeIndex = -1
              this.activeId = null
              if (activeRow && document.activeElement === activeRow) activeRow.blur()
            },
            setActive(index) {
              const rows = this.rows()
              if (rows.length === 0) return
              rows.forEach((row) => row.classList.remove("ring-2", "ring-indigo-400", "ring-offset-2"))
              this.activeIndex = Math.max(0, Math.min(index, rows.length - 1))
              const row = rows[this.activeIndex]
              this.activeId = row.dataset.linkId
              row.classList.add("ring-2", "ring-indigo-400", "ring-offset-2")

              const rect = row.getBoundingClientRect()
              const top = this.visibleTop()
              const bottom = window.innerHeight - 12

              if (rect.top < top) window.scrollBy(0, rect.top - top)
              else if (rect.bottom > bottom) window.scrollBy(0, rect.bottom - bottom)

              row.focus({preventScroll: true})
            },
            inEditable(target) {
              return !!(target && target.closest("input, textarea, select, [contenteditable='true']"))
            },
            handleKeydown(event) {
              if (event.isComposing || event.keyCode === 229) return
              if (document.getElementById("uncollect-confirmation")) {
                if (event.key === "Escape") {
                  event.preventDefault()
                  this.pushEvent("cancel-uncollect", {})
                }
                return
              }
              if (document.getElementById("delete-confirmation")) {
                if (event.key === "Escape") {
                  event.preventDefault()
                  this.pushEvent("cancel-delete", {})
                }
                return
              }

              if (event.key === "Escape" && this.inEditable(event.target)) {
                event.preventDefault()
                event.target.blur()
                return
              }
              if (event.ctrlKey || event.metaKey || event.altKey) return

              if (event.key === "Escape") {
                event.preventDefault()

                if (this.helpOpen) {
                  this.toggleHelp()
                  return
                }

                const panel = document.getElementById("feed-panel")

                if (panel) {
                  const panelRow = panel.closest("[data-link-id]")
                  const panelIndex = this.rows().indexOf(panelRow)

                  const activeIndex = panelIndex >= 0 ? panelIndex : this.activeIndex
                  if (activeIndex >= 0) this.setActive(activeIndex)
                  this.pushEvent("close-panel", {})
                  return
                }

                this.clearActive()
                return
              }

              const isScopeArrow = event.key === "ArrowLeft" || event.key === "ArrowRight"
              if (
                isScopeArrow &&
                  !this.helpOpen &&
                  document.querySelector("#feed-panel form")
              ) {
                if (!this.inEditable(event.target)) event.preventDefault()
                this.pushEvent("scope-switch-blocked", {})
                return
              }

              if (this.inEditable(event.target)) return

              if (event.key === "h" || event.key === "?") {
                event.preventDefault()
                this.toggleHelp()
                return
              }

              if (this.helpOpen) return

              const row = this.activeRow()

              switch (event.key) {
                case "j":
                case "ArrowDown":
                  event.preventDefault()
                  this.moveActive(1)
                  break
                case "f":
                  event.preventDefault()
                  this.closePanel()
                  this.setActive(0)
                  break
                case "n":
                  event.preventDefault()
                  this.nextPage()
                  break
                case "k":
                case "ArrowUp":
                  event.preventDefault()
                  this.moveActive(-1)
                  break
                case "ArrowLeft":
                case "ArrowRight": {
                  const direction = event.key === "ArrowLeft" ? -1 : 1
                  const scopeLink = this.scopeLinkAt(direction)
                  if (scopeLink) {
                    event.preventDefault()
                    scopeLink.click()
                  }
                  break
                }
                case "Enter":
                  if (!row) return
                  event.preventDefault()
                  this.pushEvent("open-panel", {id: row.dataset.linkId})
                  break
                case "o":
                  if (!row) return
                  event.preventDefault()
                  window.open(row.dataset.linkUrl, "_blank", "noopener,noreferrer")
                  break
                case "c":
                  if (!row) return
                  event.preventDefault()
                  this.pushEvent("collect", {id: row.dataset.linkId})
                  break
                case "u":
                  if (!row || row.dataset.collected !== "true" || !row.dataset.userLinkId) return
                  event.preventDefault()
                  this.pushEvent("uncollect", {id: row.dataset.userLinkId, "link-id": row.dataset.linkId})
                  break
                case "d":
                  if (!row || row.dataset.canDelete !== "true") return
                  event.preventDefault()
                  this.pushEvent("delete-link", {id: row.dataset.linkId})
                  break
                case "t": {
                  const panelRow = document.getElementById("feed-panel")?.closest("[data-link-id]")
                  const selectedRow = panelRow || row
                  if (!selectedRow || selectedRow.dataset.canEditTags !== "true") return
                  event.preventDefault()
                  this.focusInput(`add-tag-input-${selectedRow.dataset.linkId}`)
                  break
                }
                case "i": {
                  const panelRow = document.getElementById("feed-panel")?.closest("[data-link-id]")
                  const selectedRow = panelRow || row
                  if (!selectedRow || selectedRow.dataset.collected !== "true") return
                  event.preventDefault()
                  if (panelRow === selectedRow) {
                    this.focusInput(`personal-note-${selectedRow.dataset.linkId}`, true)
                  } else {
                    this.pendingFocus = selectedRow.dataset.linkId
                    this.pushEvent("open-panel", {id: selectedRow.dataset.linkId})
                  }
                  break
                }
                case "/":
                  event.preventDefault()
                  const searchInput = document.querySelector("#home-search input")
                  if (searchInput) this.focusInput(searchInput.id, true)
                  break
              }
            },
            handleClick(event) {
              if (event.target.closest("#home-load-more") && !this.loadingMore) {
                this.loadingMore = true
                this.showFeedLoading()
              }

              if (event.target.id === "feed-keys-help") {
                this.toggleHelp()
                return
              }

              if (event.target.closest("#feed-keys-help-button") || event.target.closest("#feed-keys-help-close")) {
                event.preventDefault()
                this.toggleHelp()
                return
              }

              const row = event.target.closest("[data-link-id]")
              if (!row) return

              if (event.target.closest("button[aria-controls='feed-panel']")) {
                this.setActive(this.rows().indexOf(row))
                return
              }

              if (event.target.closest("a, button, input, textarea, select, label")) return

              this.setActive(this.rows().indexOf(row))
              const panelRow = document.getElementById("feed-panel")?.closest("[data-link-id]")
              if (panelRow !== row) this.pushEvent("open-panel", {id: row.dataset.linkId})
            },
            toggleHelp() {
              const overlay = document.getElementById("feed-keys-help")
              if (!overlay) return
              this.helpOpen = !this.helpOpen
              overlay.classList.toggle("hidden", !this.helpOpen)
              overlay.classList.toggle("flex", this.helpOpen)

              if (this.helpOpen) {
                this.lastFocus = document.activeElement
                document.getElementById("feed-keys-help-close")?.focus()
              } else if (this.lastFocus) {
                this.lastFocus.focus()
                this.lastFocus = null
              }
            }
          }
        </script>

        <script :type={Phoenix.LiveView.ColocatedHook} name=".UncollectDialog">
          export default {
            mounted() {
              this.el.querySelector("#uncollect-cancel")?.focus()
              this.onKeydown = (event) => {
                if (event.key !== "Tab") return

                const focusable = Array.from(this.el.querySelectorAll("button:not([disabled])"))
                if (focusable.length === 0) return

                const first = focusable[0]
                const last = focusable[focusable.length - 1]

                if (event.shiftKey && document.activeElement === first) {
                  event.preventDefault()
                  last.focus()
                } else if (!event.shiftKey && document.activeElement === last) {
                  event.preventDefault()
                  first.focus()
                }
              }

              this.el.addEventListener("keydown", this.onKeydown)
            },
            destroyed() {
              this.el.removeEventListener("keydown", this.onKeydown)

              const focusTarget =
                document.getElementById(this.el.dataset.focusReturn) ||
                document.querySelector("#home-links article") ||
                document.querySelector("#home-search input")

              focusTarget?.focus()
            }
          }
        </script>

        <script :type={Phoenix.LiveView.ColocatedHook} name=".DeleteDialog">
          export default {
            mounted() {
              this.el.querySelector("#delete-cancel")?.focus()
              this.onKeydown = (event) => {
                if (event.key !== "Tab") return

                const focusable = Array.from(this.el.querySelectorAll("button:not([disabled])"))
                if (focusable.length === 0) return

                const first = focusable[0]
                const last = focusable[focusable.length - 1]

                if (event.shiftKey && document.activeElement === first) {
                  event.preventDefault()
                  last.focus()
                } else if (!event.shiftKey && document.activeElement === last) {
                  event.preventDefault()
                  first.focus()
                }
              }

              this.el.addEventListener("keydown", this.onKeydown)
            },
            destroyed() {
              this.el.removeEventListener("keydown", this.onKeydown)

              const focusTarget =
                document.getElementById(this.el.dataset.focusReturn) ||
                document.querySelector("#home-links article") ||
                document.querySelector("#home-search input")

              focusTarget?.focus()
            }
          }
        </script>

        <script :type={Phoenix.LiveView.ColocatedHook} name=".PinnedFavicon">
          export default {
            mounted() {
              this.hideBrokenImage = () => this.el.classList.add("hidden")
              this.el.addEventListener("error", this.hideBrokenImage)

              if (this.el.complete && this.el.naturalWidth === 0) {
                this.hideBrokenImage()
              }
            },
            destroyed() {
              this.el.removeEventListener("error", this.hideBrokenImage)
            }
          }
        </script>

        <script :type={Phoenix.LiveView.ColocatedHook} name=".CopyLink">
          export default {
            mounted() {
              this.onClick = async () => {
                const url = this.el.dataset.url
                if (!url) return
                try {
                  await navigator.clipboard.writeText(url)
                  this.pushEvent("url-copied", {})
                } catch (_error) {}
              }
              this.el.addEventListener("click", this.onClick)
            },
            destroyed() {
              this.el.removeEventListener("click", this.onClick)
            }
          }
        </script>
      </section>
    </Layouts.app>
    """
  end
end
