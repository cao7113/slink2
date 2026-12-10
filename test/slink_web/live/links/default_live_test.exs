defmodule SlinkWeb.Links.DefaultLiveTest do
  use SlinkWeb.ConnCase

  import Phoenix.LiveViewTest
  import ExUnit.CaptureLog

  require Ash.Query

  alias Slink.Links.Link
  alias Slink.Links.Site
  alias Slink.Links.UserLink
  alias Slink.LinksFixtures, as: Fixtures

  describe "visitors" do
    test "see public links only and are invited to sign in", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-guest-author@example.com")
      public = Fixtures.link_fixture(author, %{title: "Public article"})

      private =
        Fixtures.link_fixture(author, %{title: "Private article", visibility: :private})

      {:ok, view, _html} = live(conn, ~p"/")

      assert has_element?(view, "#link-#{public.id}")
      refute has_element?(view, "#delete-link-#{public.id}")

      assert has_element?(
               view,
               "#link-#{public.id} h2 a[href='#{public.url}'][target='_blank']"
             )

      assert has_element?(
               view,
               "#link-#{public.id} h2 a > span.hero-arrow-top-right-on-square"
             )

      refute has_element?(view, "#link-#{private.id}")
      assert has_element?(view, "#sign-in-link")
      refute has_element?(view, "#pinned-toolbar")
      refute has_element?(view, "#home-sign-in-link")
      refute has_element?(view, "#home-extension-link")
      assert has_element?(view, "#home-toolbar.sticky")
      assert has_element?(view, "#home-links")
      assert has_element?(view, "#home-sidebar #home-tags")
      assert has_element?(view, "#home-sidebar #home-popular-sites")
      assert has_element?(view, "#home-scope-all")
      refute has_element?(view, "#home-scope-collected")
      refute has_element?(view, "#home-scope-uncollected")
      refute has_element?(view, "#home-scope-pinned")
      refute has_element?(view, "#home-scope-mine")
    end

    test "clicking collect sends them to sign in", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-guest-collect@example.com")
      link = Fixtures.link_fixture(author, %{title: "Collect me"})

      {:ok, view, _html} = live(conn, ~p"/")

      assert {:error, {:redirect, %{to: "/auth/user/authx"}}} =
               view |> element("#collect-#{link.id}") |> render_click()
    end

    test "see an empty state when there are no public links", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/")

      assert has_element?(view, "#home-empty")
      assert has_element?(view, "#home-tags-empty")
      assert has_element?(view, "#home-sites-empty")
      assert has_element?(view, "#home-tags-count", "0")
      assert has_element?(view, "#home-sites-count", "0")
      refute has_element?(view, "#home-load-more")
    end

    test "compact rows show submitter and relative submission time", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-compact-metadata@example.com")
      link = Fixtures.link_fixture(author, %{title: "Compact metadata"})

      {:ok, view, _html} = live(conn, ~p"/")

      assert has_element?(
               view,
               "#link-#{link.id}",
               "by #{String.slice(link.submitter_id, 0, 6)}"
             )

      assert has_element?(
               view,
               "#submitted-at-#{link.id}[datetime='#{DateTime.to_iso8601(link.inserted_at)}']",
               "just now"
             )

      assert has_element?(view, "#link-#{link.id}", "submitted about")
    end

    test "load more appends the next page", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-pages@example.com")

      links =
        for index <- 1..25 do
          Fixtures.link_fixture(author, %{title: "Paged link #{index}"})
        end

      oldest = List.first(links)
      newest = List.last(links)

      {:ok, view, _html} = live(conn, ~p"/")

      refute has_element?(view, "#link-#{oldest.id}")
      assert has_element?(view, "#home-links[data-page-size='20']")
      assert has_element?(view, "#home-feed-loading[role='status']")
      assert has_element?(view, "#link-number-#{newest.id}", "#1")
      assert has_element?(view, "#home-load-more")

      view |> element("#home-load-more") |> render_click()

      assert has_element?(view, "#link-#{oldest.id}")
      assert has_element?(view, "#link-number-#{oldest.id}", "#25")
      refute has_element?(view, "#home-load-more")
      assert has_element?(view, "#home-feed-end[role='status']")
    end

    test "auto-loads at most three pages, then keeps manual pagination available", %{
      conn: conn
    } do
      author = Fixtures.eligible_user_fixture("default-auto-pages@example.com")

      links =
        for index <- 1..101 do
          Fixtures.link_fixture(author, %{title: "Auto-paged link #{index}"})
        end

      oldest = List.first(links)
      {:ok, view, _html} = live(conn, ~p"/")

      assert has_element?(view, "#home-links[data-page-size='20'][data-auto-load-enabled='true']")

      Enum.each(1..2, fn _ ->
        view |> element("#home-links") |> render_hook("auto-load-more", %{})
      end)

      refute has_element?(view, "#link-#{oldest.id}")
      assert has_element?(view, "#home-links[data-auto-load-enabled='false']")
      assert has_element?(view, "#home-load-more")

      view |> element("#home-links") |> render_hook("auto-load-more", %{})

      refute has_element?(view, "#link-#{oldest.id}")

      view |> element("#home-load-more") |> render_click()

      assert has_element?(view, "#link-#{Enum.at(links, 21).id}")
    end

    test "identity scopes fall back to all", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-guest-mine@example.com")
      public = Fixtures.link_fixture(author, %{title: "Public"})

      {:ok, view, _html} = live(conn, ~p"/?scope=mine")

      assert has_element?(view, "#link-#{public.id}")
      assert has_element?(view, ~s|#home-scope-all[aria-current="page"]|)
    end
  end

  describe "signed-in users" do
    test "all includes own private links but not other users'", %{conn: conn} do
      alice = Fixtures.eligible_user_fixture("default-alice@example.com")
      bob = Fixtures.eligible_user_fixture("default-bob@example.com")

      own_private = Fixtures.link_fixture(alice, %{title: "Mine", visibility: :private})
      other_private = Fixtures.link_fixture(bob, %{title: "Theirs", visibility: :private})

      {:ok, view, _html} = signed_in(conn, alice) |> live(~p"/")

      assert has_element?(view, "#link-#{own_private.id}")
      refute has_element?(view, "#link-#{other_private.id}")
      assert view |> element("#link-#{own_private.id}") |> render() =~ "Private"
    end

    test "scope chips filter the list and patch the URL", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-scope-author@example.com")
      user = Fixtures.user_fixture("default-scope-user@example.com")

      collected = Fixtures.link_fixture(author, %{title: "Collected"})
      uncollected = Fixtures.link_fixture(author, %{title: "Not collected"})
      _user_link = Fixtures.collect_fixture(user, collected)

      {:ok, view, _html} = signed_in(conn, user) |> live(~p"/")

      assert has_element?(
               view,
               "#home-scope-all + #home-scope-pinned + #home-scope-collected + #home-scope-uncollected + #home-scope-mine"
             )

      assert has_element?(view, "#home-scope-collected", "Collected")
      assert has_element?(view, "#link-#{collected.id}")
      assert has_element?(view, "#link-#{uncollected.id}")

      view |> element("#home-scope-collected") |> render_click()
      assert_patch(view, ~p"/?scope=collected")

      assert has_element?(view, "#link-#{collected.id}")
      refute has_element?(view, "#link-#{uncollected.id}")

      view |> element("#home-scope-all") |> render_click()
      assert_patch(view, ~p"/")

      assert has_element?(view, "#link-#{uncollected.id}")
    end

    test "pinning is independent of collection and the pinned scope lists pins", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-pin-author@example.com")
      user = Fixtures.user_fixture("default-pin-user@example.com")
      pinned_link = Fixtures.link_fixture(author, %{title: "Pinned without collecting"})
      other_link = Fixtures.link_fixture(author, %{title: "Not pinned"})

      {:ok, view, _html} = signed_in(conn, user) |> live(~p"/")

      assert has_element?(
               view,
               "#pin-toggle-#{pinned_link.id}[title='Pin to keep this link in your Pinned list']"
             )

      assert has_element?(view, "#pin-toggle-#{pinned_link.id} span.hero-map-pin")

      view |> element("#pin-toggle-#{pinned_link.id}") |> render_click()

      assert has_element?(view, "#pinned-toolbar-link-#{pinned_link.id}")
      assert has_element?(view, "#pinned-toolbar-unpin-#{pinned_link.id}")

      assert has_element?(
               view,
               "#pin-toggle-#{pinned_link.id}[title='Unpin to remove this link from your Pinned list']"
             )

      assert has_element?(view, "#pin-toggle-#{pinned_link.id} span.hero-map-pin")

      assert has_element?(view, "#link-#{pinned_link.id}[data-pinned='true']")
      assert has_element?(view, "#link-#{pinned_link.id}[data-collected='false']")

      assert {:ok, %UserLink{collected_at: nil, pinned_at: %DateTime{}}} =
               UserLink.fetch(user, pinned_link.id)

      view |> element("#home-scope-pinned") |> render_click()

      assert_patch(view, ~p"/?scope=pinned")
      assert has_element?(view, "#home-scope-pinned[aria-current='page']")
      assert has_element?(view, "#link-#{pinned_link.id}")
      refute has_element?(view, "#link-#{other_link.id}")

      view |> element("#pin-toggle-#{pinned_link.id}") |> render_click()

      refute has_element?(view, "#pinned-toolbar-link-#{pinned_link.id}")
      refute has_element?(view, "#pinned-toolbar-unpin-#{pinned_link.id}")
      refute has_element?(view, "#link-#{pinned_link.id}")
      assert has_element?(view, "#home-empty")

      assert {:ok, %UserLink{collected_at: nil, pinned_at: nil}} =
               UserLink.fetch(user, pinned_link.id)
    end

    test "pinned toolbar shows at most 20 links and links to the full pinned list", %{
      conn: conn
    } do
      author = Fixtures.eligible_user_fixture("default-toolbar-author@example.com")
      user = Fixtures.user_fixture("default-toolbar-user@example.com")
      now = DateTime.utc_now()

      links =
        for index <- 1..21 do
          link = Fixtures.link_fixture(author, %{title: "Toolbar link #{index}"})

          Fixtures.pin_fixture(user, link, %{
            pinned_at: DateTime.add(now, -index, :second)
          })

          link
        end

      {:ok, view, _html} = signed_in(conn, user) |> live(~p"/")

      for link <- Enum.take(links, 20) do
        assert has_element?(
                 view,
                 "#pinned-toolbar-link-#{link.id}[href='#{link.url}'][target='_blank']"
               )
      end

      overflow_link = List.last(links)
      refute has_element?(view, "#pinned-toolbar-link-#{overflow_link.id}")
      assert has_element?(view, "#pinned-toolbar-more[href='/?scope=pinned']", "View all")
      first_link_id = List.first(links).id
      assert has_element?(view, "#pinned-toolbar-link-#{first_link_id} span.hero-link")
      refute has_element?(view, "#pinned-toolbar-favicon-#{first_link_id}")
    end

    test "pinned toolbar icon opens the list and labels use the private title", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-toolbar-title-author@example.com")
      user = Fixtures.user_fixture("default-toolbar-title-user@example.com")
      admin = Fixtures.admin_user_fixture("default-toolbar-title-admin@example.com")
      shared_title = "Shared title"
      private_title = "My private bookmark title that should be truncated"
      link = Fixtures.link_fixture(author, %{title: shared_title})
      site = Ash.get!(Site, link.site_id, domain: Slink.Links, actor: admin)

      assert {:ok, _site} =
               site
               |> Ash.Changeset.for_update(
                 :update,
                 %{favicon_url: "https://example.com/favicon.ico"},
                 actor: admin
               )
               |> Ash.update(domain: Slink.Links, actor: admin)

      Fixtures.collect_fixture(user, link, %{title: private_title})
      assert {:ok, _user_link} = Slink.Links.pin_link(user, link.id)

      {:ok, view, _html} = signed_in(conn, user) |> live(~p"/")

      assert has_element?(
               view,
               "#pinned-toolbar-home[href='/?scope=pinned'][title='Pin to keep this link in your Pinned list']"
             )

      assert has_element?(
               view,
               "#pinned-toolbar-link-#{link.id} span.min-w-0.truncate",
               private_title
             )

      assert has_element?(
               view,
               "#pinned-toolbar-favicon-#{link.id}[src='https://example.com/favicon.ico'][phx-update='ignore']"
             )

      refute has_element?(view, "#pinned-toolbar-link-#{link.id}", shared_title)
    end

    test "pinned toolbar can unpin a link directly", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-toolbar-unpin-author@example.com")
      user = Fixtures.user_fixture("default-toolbar-unpin-user@example.com")
      link = Fixtures.link_fixture(author, %{title: "Unpin from toolbar"})
      Fixtures.pin_fixture(user, link)

      {:ok, view, _html} = signed_in(conn, user) |> live(~p"/")

      view |> element("#pinned-toolbar-unpin-#{link.id}") |> render_click()

      refute has_element?(view, "#pinned-toolbar-link-#{link.id}")

      assert {:ok, %UserLink{pinned_at: nil}} = UserLink.fetch(user, link.id)
    end

    test "sort direction toggles and remains in the URL when sort changes", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-sort-direction-author@example.com")
      Fixtures.link_fixture(author, %{title: "Sortable"})

      {:ok, view, _html} = live(conn, ~p"/?q=sortable")

      assert has_element?(view, "#home-sort-direction[aria-label='Sort ascending']")

      view |> element("#home-sort-direction") |> render_click()

      assert_patch(view, ~p"/?direction=asc&q=sortable")
      assert has_element?(view, "#home-sort-direction[aria-label='Sort descending']")

      view |> element("#home-sort-submitted") |> render_click()

      assert_patch(view, ~p"/?direction=asc&q=sortable&sort=submitted")
    end

    test "collected sort is only offered in the collected scope", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-sort-author@example.com")
      user = Fixtures.user_fixture("default-sort-user@example.com")
      link = Fixtures.link_fixture(author, %{title: "Sortable"})
      _user_link = Fixtures.collect_fixture(user, link)

      {:ok, view, _html} = signed_in(conn, user) |> live(~p"/")

      refute has_element?(view, "#home-sort-collected")
      assert has_element?(view, "#home-sort-updated")
      assert has_element?(view, "#home-sort-submitted")

      {:ok, view, _html} = signed_in(conn, user) |> live(~p"/?scope=collected")

      assert has_element?(view, ~s|#home-sort-collected[aria-current="page"]|)

      view |> element("#home-sort-updated") |> render_click()
      assert_patch(view, ~p"/?#{[scope: "collected", sort: "updated"]}")
    end

    test "collecting from all flips the row in place", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-collect-author@example.com")
      user = Fixtures.user_fixture("default-collect-user@example.com")
      link = Fixtures.link_fixture(author, %{title: "Worth saving"})

      {:ok, view, _html} = signed_in(conn, user) |> live(~p"/")

      assert has_element?(
               view,
               "#collect-#{link.id}[aria-label='Collect link'][title='Collect'] span.hero-bookmark"
             )

      refute has_element?(view, "#collect-#{link.id}", "Collect")

      view |> element("#collect-#{link.id}") |> render_click()

      refute has_element?(view, "#collect-#{link.id}")

      assert has_element?(
               view,
               "#uncollect-#{user_link_id(user, link)}[aria-label='Uncollect link'][title='Uncollect'] span.hero-bookmark-slash"
             )

      refute has_element?(view, "#uncollect-#{user_link_id(user, link)}", "Uncollect")

      assert has_element?(
               view,
               "#link-actions-#{link.id} #uncollect-#{user_link_id(user, link)}"
             )

      assert user_link_id(user, link)
    end

    test "collecting an already collected row refreshes its time", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-recollect-author@example.com")
      user = Fixtures.user_fixture("default-recollect-user@example.com")
      link = Fixtures.link_fixture(author, %{title: "Already saved"})
      other_link = Fixtures.link_fixture(author, %{title: "More recent"})
      collected_at = DateTime.add(DateTime.utc_now(), -86_400, :second)
      other_collected_at = DateTime.add(DateTime.utc_now(), -3_600, :second)

      _user_link =
        Fixtures.collect_fixture(user, link, %{
          collected_at: collected_at,
          personal_note: "Keep this note"
        })

      Fixtures.collect_fixture(user, other_link, %{collected_at: other_collected_at})

      {:ok, view, _html} =
        signed_in(conn, user) |> live(~p"/?scope=collected&sort=collected")

      assert rendered_link_ids(view) == ["link-#{other_link.id}", "link-#{link.id}"]

      view |> render_hook("collect", %{"id" => link.id})

      assert {:ok, %UserLink{collected_at: refreshed_at, personal_note: "Keep this note"}} =
               UserLink.fetch(user, link.id)

      assert DateTime.compare(refreshed_at, collected_at) == :gt
      assert rendered_link_ids(view) == ["link-#{link.id}", "link-#{other_link.id}"]

      assert has_element?(
               view,
               "#flash-info",
               "Collected again at #{Calendar.strftime(refreshed_at, "%Y-%m-%d %H:%M")}"
             )

      assert has_element?(view, "#flash-info.toast-bottom.toast-end")
    end

    test "collecting from uncollected removes the row", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-uncollected-author@example.com")
      user = Fixtures.user_fixture("default-uncollected-user@example.com")
      link = Fixtures.link_fixture(author, %{title: "Uncollected"})

      {:ok, view, _html} = signed_in(conn, user) |> live(~p"/?scope=uncollected")

      assert has_element?(view, "#link-#{link.id}")

      view |> element("#collect-#{link.id}") |> render_click()

      refute has_element?(view, "#link-#{link.id}")
    end

    test "uncollecting from all keeps the row as uncollected", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-uncollect-author@example.com")
      user = Fixtures.user_fixture("default-uncollect-user@example.com")
      link = Fixtures.link_fixture(author, %{title: "Temporary"})

      user_link =
        Fixtures.collect_fixture(user, link, %{
          title: "Private title",
          personal_note: "Private note"
        })

      {:ok, view, _html} = signed_in(conn, user) |> live(~p"/")

      assert has_element?(
               view,
               "#uncollect-#{user_link.id}[aria-label='Uncollect link'] span.hero-bookmark-slash"
             )

      view |> element("#uncollect-#{user_link.id}") |> render_click()

      assert has_element?(view, "#uncollect-confirmation[role='alertdialog']")

      assert has_element?(
               view,
               "#uncollect-confirmation",
               "private title, note, and pin are kept"
             )

      assert has_element?(view, "#uncollect-cancel")
      assert has_element?(view, "#uncollect-confirm")

      assert {:ok, %UserLink{title: "Private title", personal_note: "Private note"}} =
               fetch_user_link(user, link)

      view |> element("#uncollect-cancel") |> render_click()

      refute has_element?(view, "#uncollect-confirmation")

      assert {:ok, %UserLink{title: "Private title", personal_note: "Private note"}} =
               fetch_user_link(user, link)

      view |> element("#uncollect-#{user_link.id}") |> render_click()
      view |> element("#uncollect-confirm") |> render_click()

      refute has_element?(view, "#uncollect-confirmation")
      assert has_element?(view, "#link-#{link.id}")
      assert has_element?(view, "#collect-#{link.id}")

      assert {:ok,
              %UserLink{
                collected_at: nil,
                title: "Private title",
                personal_note: "Private note"
              }} = fetch_user_link(user, link)
    end

    test "uncollecting from collected removes the row", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-collected-author@example.com")
      user = Fixtures.user_fixture("default-collected-user@example.com")
      link = Fixtures.link_fixture(author, %{title: "Temporary"})
      user_link = Fixtures.collect_fixture(user, link)

      {:ok, view, _html} = signed_in(conn, user) |> live(~p"/?scope=collected")

      assert has_element?(view, "#link-#{link.id}")

      view |> element("#uncollect-#{user_link.id}") |> render_click()

      assert has_element?(view, "#uncollect-confirmation[role='alertdialog']")
      view |> element("#uncollect-confirm") |> render_click()

      refute has_element?(view, "#link-#{link.id}")
      assert {:ok, %UserLink{collected_at: nil}} = fetch_user_link(user, link)
    end

    test "submitter can confirm or cancel deleting their link", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-delete-author@example.com")
      link = Fixtures.link_fixture(author, %{title: "Delete me", tag_names: ["temporary"]})
      Fixtures.collect_fixture(author, link)

      {:ok, view, _html} = signed_in(conn, author) |> live(~p"/")

      assert has_element?(
               view,
               "#delete-link-#{link.id}[aria-label='Delete link'][title='Delete this link permanently'] span.hero-trash"
             )

      view |> element("#delete-link-#{link.id}") |> render_click()

      assert has_element?(view, "#delete-confirmation[role='alertdialog']")
      assert has_element?(view, "#delete-cancel")
      assert has_element?(view, "#delete-confirm")

      view |> element("#delete-cancel") |> render_click()

      refute has_element?(view, "#delete-confirmation")
      assert has_element?(view, "#link-#{link.id}")

      view |> element("#delete-link-#{link.id}") |> render_click()
      view |> element("#delete-confirm") |> render_click()

      refute has_element?(view, "#link-#{link.id}")
      refute has_element?(view, "#delete-confirmation")
      assert has_element?(view, "#flash-info", ~s|Deleted link "Delete me"|)
      assert [] = Ash.read!(Link, domain: Slink.Links, authorize?: false)
      assert [] = Ash.read!(UserLink, domain: Slink.Links, authorize?: false)
    end

    test "deleting selects the next row or the previous row at the end", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-delete-neighbor@example.com")
      previous = Fixtures.link_fixture(author, %{title: "Previous"})
      deleted = Fixtures.link_fixture(author, %{title: "Delete this middle row"})
      next = Fixtures.link_fixture(author, %{title: "Next"})

      {:ok, view, _html} = signed_in(conn, author) |> live(~p"/")

      assert rendered_link_ids(view) ==
               ["link-#{next.id}", "link-#{deleted.id}", "link-#{previous.id}"]

      view |> element("#delete-link-#{deleted.id}") |> render_click()
      view |> element("#delete-confirm") |> render_click()

      assert rendered_link_ids(view) == ["link-#{next.id}", "link-#{previous.id}"]
      assert_push_event(view, "feed-select-index", %{index: 1})

      view |> element("#delete-link-#{previous.id}") |> render_click()
      view |> element("#delete-confirm") |> render_click()

      assert rendered_link_ids(view) == ["link-#{next.id}"]
      assert_push_event(view, "feed-select-index", %{index: 1})
    end

    test "non-submitters cannot see or trigger link deletion", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-delete-owner@example.com")
      viewer = Fixtures.user_fixture("default-delete-viewer@example.com")
      link = Fixtures.link_fixture(author, %{title: "Not yours"})

      {:ok, view, _html} = signed_in(conn, viewer) |> live(~p"/")

      refute has_element?(view, "#delete-link-#{link.id}")

      view |> render_hook("delete-link", %{"id" => link.id})

      refute has_element?(view, "#delete-confirmation")
      assert has_element?(view, "#flash-error", "You do not have permission to delete this link.")
      assert [_link] = Ash.read!(Link, domain: Slink.Links, authorize?: false)
    end

    test "?tab= is ignored and the default view is shown", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-tab-author@example.com")
      user = Fixtures.user_fixture("default-tab-user@example.com")
      collected = Fixtures.link_fixture(author, %{title: "Collected"})
      uncollected = Fixtures.link_fixture(author, %{title: "Uncollected"})
      _user_link = Fixtures.collect_fixture(user, collected)

      {:ok, view, _html} = signed_in(conn, user) |> live(~p"/?tab=library")

      assert has_element?(view, "#link-#{collected.id}")
      assert has_element?(view, "#link-#{uncollected.id}")
      assert has_element?(view, ~s|#home-scope-all[aria-current="page"]|)
    end

    test "shows the user's own note but never another user's", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-note-author@example.com")
      collector = Fixtures.user_fixture("default-note-collector@example.com")
      viewer = Fixtures.user_fixture("default-note-viewer@example.com")
      link = Fixtures.link_fixture(author, %{title: "Shared"})

      _collector_link =
        Fixtures.collect_fixture(collector, link, %{
          title: "Collector title",
          personal_note: "Collector private note"
        })

      {:ok, viewer_view, _html} = signed_in(conn, viewer) |> live(~p"/")

      refute has_element?(viewer_view, "#compact-note-#{link.id}")
      refute render(viewer_view) =~ "Collector private note"
      refute render(viewer_view) =~ "Collector title"

      {:ok, collector_view, _html} = signed_in(conn, collector) |> live(~p"/")

      assert has_element?(collector_view, "#compact-note-#{link.id}")
      assert render(collector_view) =~ "Collector private note"
    end

    test "empty states follow the current scope", %{conn: conn} do
      user = Fixtures.user_fixture("default-empty-user@example.com")

      {:ok, view, _html} = signed_in(conn, user) |> live(~p"/?scope=collected")

      assert has_element?(view, "#home-empty")

      {:ok, view, _html} = signed_in(conn, user) |> live(~p"/?scope=mine")

      assert has_element?(view, "#home-empty")
    end
  end

  describe "personal editing" do
    test "rows show note summaries and reveal inputs only when expanded", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-edit-scope-author@example.com")
      user = Fixtures.user_fixture("default-edit-scope-user@example.com")
      collected = Fixtures.link_fixture(author, %{title: "Collected"})
      collected_without_note = Fixtures.link_fixture(author, %{title: "No note"})
      uncollected = Fixtures.link_fixture(author, %{title: "Uncollected"})

      _user_link =
        Fixtures.collect_fixture(user, collected, %{personal_note: "A useful personal note"})

      _empty_user_link = Fixtures.collect_fixture(user, collected_without_note)

      {:ok, view, _html} = signed_in(conn, user) |> live(~p"/")

      assert has_element?(view, "#compact-note-#{collected.id}", "A useful personal note")
      assert has_element?(view, "#compact-note-#{collected.id}")
      assert has_element?(view, "#compact-meta-#{collected.id}")
      assert has_element?(view, "#compact-tags-#{collected.id}")
      refute has_element?(view, "#compact-note-#{collected_without_note.id}")
      refute has_element?(view, "#personal-note-#{collected.id}")
      refute has_element?(view, "#personal-note-#{uncollected.id}")

      view |> element("#details-#{collected.id}") |> render_click()

      assert has_element?(view, "#personal-note-#{collected.id}")
      assert has_element?(view, "#link-#{collected.id} h2 a", "Collected")
      assert has_element?(view, "#feed-panel-url a")
      assert has_element?(view, "#feed-panel-meta")
      assert has_element?(view, "#feed-panel-tags")
      assert has_element?(view, "#personal-note-#{collected.id}.w-full")
      assert has_element?(view, "#personal-title-#{collected.id}")
      refute has_element?(view, "#compact-note-#{collected.id}")
      refute has_element?(view, "#feed-panel-note-summary-#{collected.id}")
    end

    test "expanded inputs preserve the current private title and note", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-edit-form-author@example.com")
      user = Fixtures.user_fixture("default-edit-form-user@example.com")
      link = Fixtures.link_fixture(author, %{title: "Shared title"})

      _user_link =
        Fixtures.collect_fixture(user, link, %{
          title: "My title",
          personal_note: "My note"
        })

      {:ok, view, _html} = signed_in(conn, user) |> live(~p"/")

      view |> element("#details-#{link.id}") |> render_click()

      assert has_element?(view, "#personal-form-#{link.id}")

      assert has_element?(
               view,
               "#personal-title-#{link.id}[value='My title']"
             )

      assert has_element?(
               view,
               "#personal-note-#{link.id}",
               "My note"
             )

      assert has_element?(view, "#personal-title-#{link.id}[phx-debounce='500']")
      assert has_element?(view, "#personal-note-#{link.id}[phx-blur='save-personal-field']")
      assert has_element?(view, "#personal-note-count-#{link.id}", "7 / 2000")
      assert has_element?(view, "#personal-save-status-#{link.id}", "Edits save automatically")

      assert has_element?(
               view,
               "#personal-title-#{link.id}[placeholder='Add your private title (optional)']"
             )

      refute has_element?(view, "label[for='personal-title-#{link.id}'] span.label")

      refute has_element?(view, "#personal-note-#{link.id}[phx-hook]")
      refute has_element?(view, "#save-personal-#{link.id}")
      refute has_element?(view, "#cancel-personal-#{link.id}")
      refute has_element?(view, "#feed-panel", "My title")
    end

    test "personal edits auto-save and update the row", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-edit-save-author@example.com")
      user = Fixtures.user_fixture("default-edit-save-user@example.com")
      link = Fixtures.link_fixture(author, %{title: "Shared title"})
      _user_link = Fixtures.collect_fixture(user, link)

      {:ok, view, _html} = signed_in(conn, user) |> live(~p"/")

      view |> element("#details-#{link.id}") |> render_click()

      view
      |> form("#personal-form-#{link.id}",
        personal: %{title: "Private title", note: "Private note"}
      )
      |> render_change()

      assert has_element?(view, "#personal-form-#{link.id}")
      assert has_element?(view, "#personal-title-#{link.id}[value='Private title']")
      assert has_element?(view, "#personal-note-#{link.id}", "Private note")
      assert has_element?(view, "#personal-note-count-#{link.id}", "12 / 2000")
      assert has_element?(view, "#personal-save-status-#{link.id}", "Saved")

      view |> element("#details-#{link.id}") |> render_click()

      assert has_element?(view, "#compact-note-#{link.id}", "Private note")

      assert {:ok, %UserLink{title: "Private title", personal_note: "Private note"}} =
               fetch_user_link(user, link)
    end

    test "editing only the note does not save the shared title as a private override", %{
      conn: conn
    } do
      author = Fixtures.eligible_user_fixture("default-note-only-author@example.com")
      user = Fixtures.user_fixture("default-note-only-user@example.com")
      link = Fixtures.link_fixture(author, %{title: "Original shared title"})
      _user_link = Fixtures.collect_fixture(user, link)

      {:ok, view, _html} = signed_in(conn, user) |> live(~p"/")

      view |> element("#details-#{link.id}") |> render_click()

      assert has_element?(
               view,
               "#personal-title-#{link.id}[placeholder='Add your private title (optional)']"
             )

      refute has_element?(view, "#personal-title-#{link.id}[value='Original shared title']")

      view
      |> form("#personal-form-#{link.id}", personal: %{title: "", note: "Just my note"})
      |> render_change()

      assert {:ok, %UserLink{title: nil, personal_note: "Just my note"}} =
               fetch_user_link(user, link)
    end

    test "leaving an edited field saves immediately", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-edit-blur-author@example.com")
      user = Fixtures.user_fixture("default-edit-blur-user@example.com")
      link = Fixtures.link_fixture(author, %{title: "Shared title"})
      _user_link = Fixtures.collect_fixture(user, link)

      {:ok, view, _html} = signed_in(conn, user) |> live(~p"/")

      view |> element("#details-#{link.id}") |> render_click()

      view
      |> element("#personal-title-#{link.id}")
      |> render_blur(%{"value" => "Blur-saved title"})

      assert has_element?(view, "#personal-title-#{link.id}[value='Blur-saved title']")
      assert {:ok, %UserLink{title: "Blur-saved title"}} = fetch_user_link(user, link)
    end

    test "failed auto-save reports an error without closing the editor", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-edit-error-author@example.com")
      user = Fixtures.user_fixture("default-edit-error-user@example.com")
      link = Fixtures.link_fixture(author, %{title: "Shared title"})
      _user_link = Fixtures.collect_fixture(user, link)
      too_long_title = String.duplicate("x", 301)

      {:ok, view, _html} = signed_in(conn, user) |> live(~p"/")

      view |> element("#details-#{link.id}") |> render_click()

      log =
        capture_log(fn ->
          view
          |> form("#personal-form-#{link.id}",
            personal: %{title: too_long_title, note: ""}
          )
          |> render_change()
        end)

      assert log =~ "failed to update personal details"
      assert has_element?(view, "#flash-group", "Could not save your changes.")
      assert has_element?(view, "#personal-form-#{link.id}")

      assert {:ok, %UserLink{title: nil}} = fetch_user_link(user, link)
    end

    test "clearing the personal fields falls back to the shared title", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-edit-clear-author@example.com")
      user = Fixtures.user_fixture("default-edit-clear-user@example.com")
      link = Fixtures.link_fixture(author, %{title: "Shared title"})

      _user_link =
        Fixtures.collect_fixture(user, link, %{
          title: "Private title",
          personal_note: "Private note"
        })

      {:ok, view, _html} = signed_in(conn, user) |> live(~p"/")

      view |> element("#details-#{link.id}") |> render_click()

      view
      |> form("#personal-form-#{link.id}", personal: %{title: "", note: ""})
      |> render_change()

      view |> element("#details-#{link.id}") |> render_click()

      assert view |> element("#link-#{link.id} h2 a") |> render() =~ "Shared title"
      refute has_element?(view, "#compact-note-#{link.id}")

      assert {:ok, %UserLink{title: nil, personal_note: nil}} = fetch_user_link(user, link)
    end

    test "the fixed arrow collapses the auto-saving editor", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-edit-toggle-author@example.com")
      user = Fixtures.user_fixture("default-edit-toggle-user@example.com")
      link = Fixtures.link_fixture(author, %{title: "Shared title"})

      _user_link = Fixtures.collect_fixture(user, link, %{title: "Kept title"})

      {:ok, view, _html} = signed_in(conn, user) |> live(~p"/")

      view |> element("#details-#{link.id}") |> render_click()
      assert has_element?(view, "#personal-form-#{link.id}")

      view |> element("#details-#{link.id}") |> render_click()

      refute has_element?(view, "#personal-form-#{link.id}")
      assert {:ok, %UserLink{title: "Kept title"}} = fetch_user_link(user, link)
    end
  end

  describe "detail panel" do
    test "opens from ?link= and shows the shared information", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-panel-author@example.com")

      link =
        Fixtures.link_fixture(author, %{
          title: "Panel article",
          desc: "Panel description"
        })

      {:ok, view, _html} = live(conn, ~p"/?link=#{link.id}")

      assert has_element?(view, "#feed-panel")
      assert has_element?(view, "#link-#{link.id} #feed-panel")
      refute has_element?(view, "#feed-panel", "Panel article")
      assert has_element?(view, "#feed-panel", "Panel description")
      assert has_element?(view, "#feed-panel", link.url)

      assert has_element?(
               view,
               "#feed-panel a[href='#{link.url}'] > span.hero-arrow-top-right-on-square"
             )

      assert has_element?(view, "#feed-panel-url #feed-panel-copy-inline")
      assert has_element?(view, "#feed-panel", "submitted about")
      assert has_element?(view, "#feed-panel", "by")
      refute has_element?(view, "#feed-panel", "URL")
      refute has_element?(view, "#feed-panel", "Submitter")
      assert has_element?(view, "#feed-panel", String.slice(link.submitter_id, 0, 6))
      refute has_element?(view, "#feed-panel-out-of-list-inline")
      assert has_element?(view, ~s|#details-#{link.id}[aria-expanded="true"]|)
      assert has_element?(view, "#collect-#{link.id}")
      refute has_element?(view, "#feed-panel-collect-inline")
    end

    test "the arrow opens the panel and patches the URL", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-panel-details@example.com")
      link = Fixtures.link_fixture(author, %{title: "Open me"})

      {:ok, view, _html} = live(conn, ~p"/")

      refute has_element?(view, "#feed-panel")

      assert has_element?(
               view,
               ~s|#details-#{link.id}[aria-expanded="false"][title="Expand details"]|
             )

      assert has_element?(view, "#link-title-row-#{link.id} #copy-link-#{link.id}")
      assert has_element?(view, "#link-actions-#{link.id} #collect-#{link.id}")
      assert has_element?(view, "#link-actions-#{link.id} #details-#{link.id}")

      view |> element("#details-#{link.id}") |> render_click()

      assert_patch(view, ~p"/?#{[link: link.id]}")
      assert has_element?(view, "#link-#{link.id} #feed-panel")
      assert has_element?(view, "#feed-panel.mt-1")
      refute has_element?(view, "#feed-panel.border-t")

      assert has_element?(
               view,
               ~s|#details-#{link.id}[aria-expanded="true"][title="Collapse details"]|
             )

      assert has_element?(view, "#link-#{link.id} h2:not(.line-clamp-2)")

      assert has_element?(view, "#link-title-row-#{link.id} #copy-link-#{link.id}")
      assert has_element?(view, "#link-actions-#{link.id} #collect-#{link.id}")

      assert has_element?(view, "#feed-panel #feed-panel-copy-inline")
    end

    test "collected time is relative in the row and absolute when expanded", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-collected-time-author@example.com")
      user = Fixtures.user_fixture("default-collected-time-user@example.com")
      link = Fixtures.link_fixture(author, %{title: "Collected time"})
      collected_at = DateTime.add(DateTime.utc_now(), -3_600, :second)
      _user_link = Fixtures.collect_fixture(user, link, %{collected_at: collected_at})

      {:ok, view, _html} = signed_in(conn, user) |> live(~p"/")

      assert has_element?(view, "#compact-collected-#{link.id}", "collected about 1h ago")
      refute has_element?(view, "#feed-panel")

      view |> element("#details-#{link.id}") |> render_click()

      assert has_element?(
               view,
               "#feed-panel time[datetime='#{DateTime.to_iso8601(collected_at)}']",
               Calendar.strftime(collected_at, "%Y-%m-%d %H:%M")
             )
    end

    test "closing the panel removes the link param", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-panel-close@example.com")
      link = Fixtures.link_fixture(author, %{title: "Close me"})

      {:ok, view, _html} = live(conn, ~p"/?link=#{link.id}")

      assert has_element?(view, "#feed-panel")

      view |> element("#details-#{link.id}") |> render_click()

      assert_patch(view, ~p"/")
      refute has_element?(view, "#feed-panel")
    end

    test "invalid or invisible links do not open a panel", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-panel-private@example.com")

      private =
        Fixtures.link_fixture(author, %{title: "Private", visibility: :private})

      {:ok, invalid_view, _html} = live(conn, ~p"/?link=not-a-uuid")
      refute has_element?(invalid_view, "#feed-panel")

      {:ok, private_view, _html} = live(conn, ~p"/?link=#{private.id}")
      refute has_element?(private_view, "#feed-panel")
    end

    test "shows an out-of-list hint when the link is filtered out", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-panel-filtered-author@example.com")
      user = Fixtures.user_fixture("default-panel-filtered-user@example.com")
      collected = Fixtures.link_fixture(author, %{title: "Collected"})
      uncollected = Fixtures.link_fixture(author, %{title: "Not collected"})
      _user_link = Fixtures.collect_fixture(user, collected)

      {:ok, view, _html} =
        signed_in(conn, user) |> live(~p"/?scope=collected&link=#{uncollected.id}")

      assert has_element?(view, "#feed-panel")
      assert has_element?(view, "#feed-panel-out-of-list-inline")
      assert has_element?(view, "#feed-panel-close-inline")
      assert has_element?(view, "#feed-panel-out-of-list-inline", "currently loaded list")
      assert has_element?(view, "#feed-panel-url #feed-panel-copy-inline")
    end

    test "submitters can add tags from the compact row", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-compact-tag-author@example.com")

      link =
        Fixtures.link_fixture(author, %{title: "Compact tag", tag_names: ["existing"]})

      {:ok, view, _html} = signed_in(conn, author) |> live(~p"/")

      assert has_element?(view, "#add-tag-form-#{link.id}")
      refute has_element?(view, "#link-#{link.id} button[id^='remove-tag-']")
      assert has_element?(view, "#link-#{link.id} a[aria-label='Filter by tag existing']")
      refute has_element?(view, "#feed-panel")

      view
      |> form("#add-tag-form-#{link.id}", tag: %{tag_name: "quick-tag"})
      |> render_submit()

      assert has_element?(
               view,
               "#compact-tags-#{link.id} a[aria-label='Filter by tag quick-tag'].rounded-md.border",
               "quick-tag"
             )

      assert has_element?(
               view,
               "#flash-info",
               ~s|Added tag "quick-tag" to "Compact tag"|
             )

      assert has_element?(view, "#add-tag-form-#{link.id}")
      refute has_element?(view, "#feed-panel")
    end

    test "submitters can add and remove tags from the expanded item", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-tag-editor-author@example.com")

      link =
        Fixtures.link_fixture(author, %{
          title: "Editable tags",
          tag_names: ["existing"]
        })

      {:ok, view, _html} = signed_in(conn, author) |> live(~p"/")

      view |> element("#details-#{link.id}") |> render_click()

      assert has_element?(view, "#add-tag-form-#{link.id}")
      assert has_element?(view, "#link-#{link.id}[data-can-edit-tags='true']")
      assert has_element?(view, "#add-tag-input-#{link.id}[aria-label='Add a tag']")

      assert has_element?(
               view,
               "#link-#{link.id} button[aria-label='Remove tag existing from this link']"
             )

      view
      |> form("#add-tag-form-#{link.id}", tag: %{tag_name: "added"})
      |> render_submit()

      assert has_element?(
               view,
               "#link-#{link.id} button[aria-label='Remove tag added from this link']"
             )

      view
      |> element("#link-#{link.id} button[aria-label='Remove tag existing from this link']")
      |> render_click()

      refute has_element?(
               view,
               "#link-#{link.id} button[aria-label='Remove tag existing from this link']"
             )

      assert has_element?(
               view,
               "#link-#{link.id} button[aria-label='Remove tag added from this link']"
             )

      assert has_element?(
               view,
               "#flash-info",
               ~s|Removed tag "existing" from "Editable tags"|
             )
    end

    test "submitters remove tags from expanded details, without a confirmation dialog", %{
      conn: conn
    } do
      author = Fixtures.eligible_user_fixture("default-compact-tag-remove@example.com")

      link =
        Fixtures.link_fixture(author, %{
          title: "Compact tag removal",
          tag_names: ["existing", "keep"]
        })

      {:ok, view, _html} = signed_in(conn, author) |> live(~p"/")

      assert has_element?(view, "#link-#{link.id} a[aria-label='Filter by tag existing']")
      refute has_element?(view, "#link-#{link.id} button[id^='remove-tag-']")
      refute has_element?(view, "#feed-panel")

      view |> element("#details-#{link.id}") |> render_click()

      view
      |> element("#link-#{link.id} button[aria-label='Remove tag existing from this link']")
      |> render_click()

      refute has_element?(
               view,
               "#link-#{link.id} button[aria-label='Remove tag existing from this link']"
             )

      assert has_element?(view, "#feed-panel-tags a[aria-label='Filter by tag keep']")
      refute has_element?(view, "#tag-remove-confirmation")

      assert has_element?(
               view,
               "#flash-info",
               ~s|Removed tag "existing" from "Compact tag removal"|
             )
    end

    test "non-submitters cannot edit shared tags", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-tag-owner@example.com")
      viewer = Fixtures.user_fixture("default-tag-viewer@example.com")
      link = Fixtures.link_fixture(author, %{title: "Protected tags", tag_names: ["owner-tag"]})

      {:ok, compact_view, _html} = signed_in(conn, viewer) |> live(~p"/")

      refute has_element?(compact_view, "#add-tag-form-#{link.id}")
      assert has_element?(compact_view, "#link-#{link.id}[data-can-edit-tags='false']")

      refute has_element?(
               compact_view,
               "#link-#{link.id} button[aria-label='Remove tag owner-tag from this link']"
             )

      {:ok, expanded_view, _html} =
        signed_in(conn, viewer) |> live(~p"/?link=#{link.id}")

      refute has_element?(expanded_view, "#add-tag-form-#{link.id}")

      refute has_element?(
               expanded_view,
               "#link-#{link.id} button[aria-label='Remove tag owner-tag from this link']"
             )
    end

    test "never shows another user's personal note", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-panel-note-author@example.com")
      collector = Fixtures.user_fixture("default-panel-note-collector@example.com")
      viewer = Fixtures.user_fixture("default-panel-note-viewer@example.com")
      link = Fixtures.link_fixture(author, %{title: "Shared"})

      _collector_link =
        Fixtures.collect_fixture(collector, link, %{
          title: "Collector private title",
          personal_note: "Collector private note"
        })

      {:ok, view, _html} = signed_in(conn, viewer) |> live(~p"/?link=#{link.id}")

      assert has_element?(view, "#feed-panel")
      refute render(view) =~ "Collector private note"
      refute render(view) =~ "Collector private title"
    end

    test "collecting while expanded reveals the personal inputs", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-panel-collect-author@example.com")
      user = Fixtures.user_fixture("default-panel-collect-user@example.com")
      link = Fixtures.link_fixture(author, %{title: "Panel collect"})

      {:ok, view, _html} = signed_in(conn, user) |> live(~p"/?link=#{link.id}")

      assert has_element?(view, "#collect-#{link.id}")

      view |> element("#collect-#{link.id}") |> render_click()

      assert has_element?(view, "#personal-form-#{link.id}")
      assert has_element?(view, "#personal-note-#{link.id}")

      assert has_element?(
               view,
               "#uncollect-#{user_link_id(user, link)}[aria-label='Uncollect link'] span.hero-bookmark-slash"
             )

      assert user_link_id(user, link)
      assert has_element?(view, "#feed-panel #personal-form-#{link.id}")
    end

    test "rows expose data attributes and the help button for keyboard use", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-panel-keys@example.com")
      link = Fixtures.link_fixture(author, %{title: "Keyboard"})

      {:ok, view, _html} = signed_in(conn, author) |> live(~p"/")

      assert has_element?(view, ~s|#link-#{link.id}[data-link-id="#{link.id}"]|)
      assert has_element?(view, ~s|#link-#{link.id}[data-collected="false"]|)
      assert has_element?(view, ~s|#link-#{link.id}[data-can-delete="true"]|)

      assert has_element?(
               view,
               "#feed-keys-help-button[aria-label='Keyboard shortcuts (press h or ?)']"
             )

      assert has_element?(view, "#feed-keys-help-button span", "⌨")
      assert has_element?(view, "#feed-keys-help-tooltip[role='tooltip']")

      assert has_element?(
               view,
               "#feed-keys-help-tooltip",
               "Open keyboard shortcuts (press h or ?)"
             )

      assert has_element?(view, "#feed-keys-help")
      assert has_element?(view, "#feed-keys-navigation")
      assert has_element?(view, "#feed-keys-help-shortcut-jk")
      assert has_element?(view, "#feed-keys-help-shortcut-arrows")
      assert has_element?(view, "#feed-keys-help-shortcut-scopes")
      assert has_element?(view, "#feed-keys-actions")
      assert has_element?(view, "#feed-keys-editing")
      assert has_element?(view, "#feed-keys-search")
      assert has_element?(view, "#feed-keys-help-shortcut-f")
      assert has_element?(view, "#feed-keys-help-shortcut-n")
      assert has_element?(view, "#feed-keys-help-shortcut-c")
      assert has_element?(view, "#feed-keys-help-shortcut-d")
      assert has_element?(view, "#feed-keys-help-shortcut-h")
      assert has_element?(view, "#feed-keys-help", "Highlight the first feed item")
      assert has_element?(view, "#feed-keys-help", "Move down one feed page")
      assert has_element?(view, "#feed-keys-help", "Cycle through scopes; wraps around")
      assert has_element?(view, "#feed-keys-help", "Collect the highlighted link")
      assert has_element?(view, "#feed-keys-help", "Request to delete the highlighted link")
      assert has_element?(view, "#feed-keys-help", "Focus the personal note")
      assert has_element?(view, "#feed-keys-help", "Focus the add-tag field")
      assert has_element?(view, "#feed-keys-help", "Focus search and move the cursor to the end")
      assert has_element?(view, "#feed-keys-help kbd", "t")
    end
  end

  describe "scope keyboard shortcuts" do
    test "shows a reminder instead of switching while an editor is expanded", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-scope-keys-author@example.com")
      user = Fixtures.user_fixture("default-scope-keys-user@example.com")
      link = Fixtures.link_fixture(author, %{title: "Expanded editor"})
      _user_link = Fixtures.collect_fixture(user, link)

      {:ok, view, _html} = signed_in(conn, user) |> live(~p"/?link=#{link.id}")

      assert has_element?(view, "#feed-panel #personal-form-#{link.id}")

      view |> render_hook("scope-switch-blocked", %{})

      assert has_element?(
               view,
               "#flash-group",
               "Close the expanded editor before switching scopes."
             )

      assert has_element?(view, ~s|#home-scope-all[aria-current="page"]|)
    end
  end

  describe "filters and search" do
    test "search submits q and filters the list", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-search-author@example.com")
      alpha = Fixtures.link_fixture(author, %{title: "Alpha guide"})
      beta = Fixtures.link_fixture(author, %{title: "Beta guide"})

      {:ok, view, _html} = live(conn, ~p"/")

      assert has_element?(view, "#home-search")
      assert has_element?(view, "#home-search input[phx-debounce='300']")

      assert has_element?(
               view,
               "#home-search-submit[aria-label='Search'] span.hero-magnifying-glass"
             )

      refute has_element?(view, "#home-search-submit", "Search")

      view |> form("#home-search", search: %{q: "alpha"}) |> render_submit()

      assert_patch(view, ~p"/?#{[q: "alpha"]}")
      assert has_element?(view, "#link-#{alpha.id}")
      refute has_element?(view, "#link-#{beta.id}")
      assert has_element?(view, "#home-filter-q")
      assert has_element?(view, "#home-search + #home-filters")
      refute has_element?(view, "#home-clear-filters")
      refute has_element?(view, "#home-filters", "Filters")
      assert has_element?(view, ~s|#home-clear-q[href="/"]|)

      view |> form("#home-search", search: %{q: ""}) |> render_submit()

      assert_patch(view, ~p"/")
      assert has_element?(view, "#link-#{beta.id}")
      refute has_element?(view, "#home-filter-q")
    end

    test "search filters as the query changes", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-live-search-author@example.com")
      alpha = Fixtures.link_fixture(author, %{title: "Alpha live search"})
      beta = Fixtures.link_fixture(author, %{title: "Beta live search"})

      {:ok, view, _html} = live(conn, ~p"/")

      view
      |> form("#home-search", search: %{q: "alpha"})
      |> render_change()

      assert_patch(view, ~p"/?#{[q: "alpha"]}")
      assert has_element?(view, "#link-#{alpha.id}")
      refute has_element?(view, "#link-#{beta.id}")

      view
      |> form("#home-search", search: %{q: ""})
      |> render_change()

      assert_patch(view, ~p"/")
      assert has_element?(view, "#link-#{beta.id}")
      refute has_element?(view, "#home-filter-q")
    end

    test "shows clear all only when multiple filters are active", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/?#{[q: "alpha", site: "example.com"]}")

      assert has_element?(view, "#home-filter-q")
      assert has_element?(view, "#home-filter-site")
      assert has_element?(view, "#home-clear-filters")

      view |> element("#home-clear-filters") |> render_click()

      assert_patch(view, ~p"/")
      refute has_element?(view, "#home-filters")
    end

    test "tag and site URLs filter the list and show chips", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-filter-author@example.com")

      tagged =
        author
        |> Fixtures.tagged_link_fixture(["Elixir"], %{
          title: "Tagged",
          url: "https://github.com/example/tagged-#{System.unique_integer([:positive])}"
        })

      _other = Fixtures.link_fixture(author, %{title: "Other"})

      {:ok, view, _html} = live(conn, ~p"/?#{[tag: "Elixir"]}")

      assert has_element?(view, "#link-#{tagged.id}")
      assert has_element?(view, "#home-filter-tag")
      assert has_element?(view, ~s|#link-#{tagged.id} a[href*="tag=Elixir"]|)
      assert has_element?(view, ~s|#link-#{tagged.id} a[href*="site=github.com"]|)
      refute has_element?(view, "#home-filter-site")

      {:ok, view, _html} = live(conn, ~p"/?#{[site: "github.com"]}")

      assert has_element?(view, "#link-#{tagged.id}")
      assert has_element?(view, "#home-filter-site")
      refute has_element?(view, "#home-filter-tag")
    end

    test "sidebar tag tabs switch and tag filters preserve existing URL filters", %{
      conn: conn
    } do
      author = Fixtures.eligible_user_fixture("default-sidebar-tags-author@example.com")

      _link =
        Fixtures.tagged_link_fixture(author, ["Existing", "Sidebar"], %{
          title: "Sidebar source"
        })

      {:ok, view, _html} =
        live(conn, ~p"/?#{[tag: "Existing", site: "example.com", q: "no-match"]}")

      assert has_element?(view, ~s|#home-tags-tab-hot[aria-pressed="true"]|)
      assert has_element?(view, "#home-tags-count", "2")
      assert has_element?(view, ~s|#home-tag-list a[aria-label="Filter by tag Sidebar"]|)
      assert has_element?(view, "#home-empty", "No matching links")

      view |> element("#home-tags-tab-latest") |> render_click()
      assert has_element?(view, ~s|#home-tags-tab-latest[aria-pressed="true"]|)
      assert has_element?(view, ~s|#home-tags-tab-hot[aria-pressed="false"]|)

      view
      |> element(~s|#home-tag-list a[aria-label="Filter by tag Sidebar"]|)
      |> render_click()

      assert_patch(
        view,
        ~p"/?#{[tag: ["Existing", "Sidebar"], site: "example.com", q: "no-match"]}"
      )

      assert has_element?(
               view,
               ~s|#home-tag-list a[aria-label="Remove tag filter Sidebar"][data-selected="true"]|
             )

      view
      |> element(~s|#home-tag-list a[aria-label="Remove tag filter Sidebar"]|)
      |> render_click()

      assert_patch(view, ~p"/?#{[tag: "Existing", site: "example.com", q: "no-match"]}")
    end

    test "sidebar site tabs filter by host and preserve other filters", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-sidebar-sites-author@example.com")

      _link =
        Fixtures.tagged_link_fixture(author, ["Existing"], %{
          title: "Site sidebar source",
          url: "https://github.com/example/sidebar-#{System.unique_integer([:positive])}"
        })

      {:ok, view, _html} =
        live(conn, ~p"/?#{[tag: "Existing", q: "no-match"]}")

      assert has_element?(view, ~s|#home-sites-tab-hot[aria-pressed="true"]|)
      assert has_element?(view, "#home-sites-count", "1")
      assert has_element?(view, ~s|#home-site-list a[aria-label="Filter by site github.com"]|)
      assert has_element?(view, "#home-empty", "No matching links")

      view |> element("#home-sites-tab-latest") |> render_click()
      assert has_element?(view, ~s|#home-sites-tab-latest[aria-pressed="true"]|)
      assert has_element?(view, ~s|#home-sites-tab-hot[aria-pressed="false"]|)

      view
      |> element(~s|#home-site-list a[aria-label="Filter by site github.com"]|)
      |> render_click()

      assert_patch(view, ~p"/?#{[tag: "Existing", site: "github.com", q: "no-match"]}")

      assert has_element?(
               view,
               ~s|#home-site-list a[aria-label="Clear site filter github.com"][data-selected="true"]|
             )

      view
      |> element(~s|#home-site-list a[aria-label="Clear site filter github.com"]|)
      |> render_click()

      assert_patch(view, ~p"/?#{[tag: "Existing", q: "no-match"]}")
    end

    test "tag chips select multiple filters, highlight selected tags, and toggle them off", %{
      conn: conn
    } do
      author = Fixtures.eligible_user_fixture("default-filter-multiple-tags-author@example.com")

      all_tags =
        Fixtures.tagged_link_fixture(author, ["Elixir", "Phoenix"], %{title: "All tags"})

      elixir_only = Fixtures.tagged_link_fixture(author, ["Elixir"], %{title: "Elixir only"})
      phoenix_only = Fixtures.tagged_link_fixture(author, ["Phoenix"], %{title: "Phoenix only"})

      {:ok, view, _html} = live(conn, ~p"/")

      view
      |> element(~s|#link-#{all_tags.id} a[aria-label="Filter by tag Elixir"]|)
      |> render_click()

      assert_patch(view, ~p"/?#{[tag: "Elixir"]}")

      assert has_element?(
               view,
               ~s|#link-#{all_tags.id} a[aria-label="Remove tag filter Elixir"][data-selected="true"]|
             )

      assert has_element?(view, "#home-filter-tag-0", "Elixir")

      view
      |> element(~s|#link-#{all_tags.id} a[aria-label="Filter by tag Phoenix"]|)
      |> render_click()

      assert_patch(view, ~p"/?#{[tag: ["Elixir", "Phoenix"]]}")
      assert has_element?(view, "#link-#{all_tags.id}")
      refute has_element?(view, "#link-#{elixir_only.id}")
      refute has_element?(view, "#link-#{phoenix_only.id}")
      assert has_element?(view, "#home-filter-tag-0", "Elixir")
      assert has_element?(view, "#home-filter-tag-1", "Phoenix")
      assert has_element?(view, "#home-clear-filters")

      assert has_element?(
               view,
               ~s|#link-#{all_tags.id} a[aria-label="Remove tag filter Elixir"][data-selected="true"]|
             )

      assert has_element?(
               view,
               ~s|#link-#{all_tags.id} a[aria-label="Remove tag filter Phoenix"][data-selected="true"]|
             )

      view
      |> element(~s|#link-#{all_tags.id} a[aria-label="Remove tag filter Elixir"]|)
      |> render_click()

      assert_patch(view, ~p"/?#{[tag: "Phoenix"]}")
      assert has_element?(view, "#link-#{all_tags.id}")
      assert has_element?(view, "#link-#{phoenix_only.id}")
      refute has_element?(view, "#link-#{elixir_only.id}")
      refute has_element?(view, "#home-filter-tag-1")
    end

    test "expanded tag chips share selected state and keep details open", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-filter-expanded-tags-author@example.com")

      link =
        Fixtures.tagged_link_fixture(author, ["Elixir", "Phoenix"], %{title: "Expanded tags"})

      {:ok, view, _html} =
        live(conn, ~p"/?#{[tag: ["Elixir", "Phoenix"], link: link.id]}")

      assert has_element?(view, "#feed-panel")

      assert has_element?(
               view,
               ~s|#feed-panel-tags a[aria-label="Remove tag filter Phoenix"][data-selected="true"]|
             )

      view
      |> element(~s|#feed-panel-tags a[aria-label="Remove tag filter Phoenix"]|)
      |> render_click()

      assert_patch(view, ~p"/?#{[tag: "Elixir", link: link.id]}")
      assert has_element?(view, "#feed-panel")

      assert has_element?(
               view,
               ~s|#feed-panel-tags a[aria-label="Remove tag filter Elixir"][data-selected="true"]|
             )

      assert has_element?(
               view,
               ~s|#feed-panel-tags a[aria-label="Filter by tag Phoenix"][data-selected="false"]|
             )
    end

    test "scope and sort links keep active filters", %{conn: conn} do
      user = Fixtures.user_fixture("default-filter-links-user@example.com")
      author = Fixtures.eligible_user_fixture("default-filter-links-author@example.com")
      _link = Fixtures.tagged_link_fixture(author, ["Elixir"], %{title: "Tagged"})

      {:ok, view, _html} = signed_in(conn, user) |> live(~p"/?#{[tag: "Elixir"]}")

      assert has_element?(view, ~s|#home-scope-collected[href*="tag=Elixir"]|)
      assert has_element?(view, ~s|#home-sort-submitted[href*="tag=Elixir"]|)
    end

    test "no matches shows the filtered empty state", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-filter-empty-author@example.com")
      _link = Fixtures.link_fixture(author, %{title: "Something else"})

      {:ok, view, _html} = live(conn, ~p"/?#{[q: "zzz-no-match"]}")

      assert has_element?(view, "#home-empty", "No matching links")
      assert has_element?(view, "#home-clear-filters-empty")
    end

    test "blank filters are ignored", %{conn: conn} do
      author = Fixtures.eligible_user_fixture("default-filter-blank-author@example.com")
      first = Fixtures.link_fixture(author, %{title: "First"})
      second = Fixtures.link_fixture(author, %{title: "Second"})

      {:ok, view, _html} = live(conn, ~p"/?#{[q: "   ", tag: "", site: ""]}")

      assert has_element?(view, "#link-#{first.id}")
      assert has_element?(view, "#link-#{second.id}")
      refute has_element?(view, "#home-filter-q")
      refute has_element?(view, "#home-filter-tag")
      refute has_element?(view, "#home-filter-site")
    end
  end

  defp signed_in(conn, user) do
    conn
    |> init_test_session(%{})
    |> AshAuthentication.Plug.Helpers.store_in_session(user)
  end

  defp user_link_id(user, link) do
    {:ok, %UserLink{id: id}} = fetch_user_link(user, link)
    id
  end

  defp fetch_user_link(user, link) do
    UserLink
    |> Ash.Query.filter(link_id == ^link.id and user_id == ^user.id)
    |> Ash.read_one(domain: Slink.Links, authorize?: false)
  end

  defp rendered_link_ids(view) do
    view
    |> render()
    |> LazyHTML.from_fragment()
    |> LazyHTML.query("#home-links [data-link-id]")
    |> LazyHTML.attribute("id")
  end
end
