defmodule SlinkWeb.HomeLiveTest do
  use SlinkWeb.ConnCase

  import Phoenix.LiveViewTest

  require Ash.Query

  alias Slink.Links.UserLink
  alias Slink.LinksFixtures, as: Fixtures

  describe "visitors" do
    test "see public links only and are invited to sign in", %{conn: conn} do
      author = Fixtures.admin_user_fixture("home-guest-author@example.com")
      public = Fixtures.link_fixture(author, %{title: "Public article"})

      private =
        Fixtures.link_fixture(author, %{title: "Private article", visibility: :private})

      {:ok, view, _html} = live(conn, ~p"/")

      assert has_element?(view, "#links-#{public.id}")
      refute has_element?(view, "#links-#{private.id}")
      assert has_element?(view, "#home-sign-in-link")
      assert has_element?(view, "#home-extension-link")
      refute has_element?(view, "#home-tabs")
    end

    test "see an empty state when there are no public links", %{conn: conn} do
      {:ok, view, _html} = live(conn, ~p"/")

      assert has_element?(view, "#home-empty")
      refute has_element?(view, "#home-load-more")
    end

    test "load more appends the next page", %{conn: conn} do
      author = Fixtures.admin_user_fixture("home-pages@example.com")

      links =
        for index <- 1..25 do
          Fixtures.link_fixture(author, %{title: "Paged link #{index}"})
        end

      oldest = List.first(links)

      {:ok, view, _html} = live(conn, ~p"/")

      refute has_element?(view, "#links-#{oldest.id}")
      assert has_element?(view, "#home-load-more")

      view |> element("#home-load-more") |> render_click()

      assert has_element?(view, "#links-#{oldest.id}")
      refute has_element?(view, "#home-load-more")
    end
  end

  describe "signed-in users" do
    test "land on the public feed and can switch to their collection", %{conn: conn} do
      author = Fixtures.admin_user_fixture("home-member-author@example.com")
      user = Fixtures.user_fixture("home-member@example.com")
      link = Fixtures.link_fixture(author, %{title: "A kept link"})
      user_link = Fixtures.collect_fixture(user, link)

      {:ok, view, _html} = signed_in(conn, user) |> live(~p"/")

      assert has_element?(view, "#home-tabs")
      assert has_element?(view, "#home-tab-discover")
      assert has_element?(view, "#links-#{link.id}")
      refute has_element?(view, "#links-#{user_link.id}")

      view |> element("#home-tab-library") |> render_click()

      assert_patch(view, ~p"/?#{[tab: "library"]}")
      assert has_element?(view, "#links-#{user_link.id}")
      assert has_element?(view, "#uncollect-#{user_link.id}")
      refute has_element?(view, "#links-#{link.id}")
    end

    test "can save a public link from the feed", %{conn: conn} do
      author = Fixtures.admin_user_fixture("home-collector-author@example.com")
      user = Fixtures.user_fixture("home-collector@example.com")
      link = Fixtures.link_fixture(author, %{title: "Worth saving"})

      {:ok, view, _html} = signed_in(conn, user) |> live(~p"/")

      assert has_element?(view, "#collect-#{link.id}")

      view |> element("#collect-#{link.id}") |> render_click()

      refute has_element?(view, "#collect-#{link.id}")

      assert {:ok, %UserLink{}} =
               UserLink
               |> Ash.Query.filter(link_id == ^link.id and user_id == ^user.id)
               |> Ash.read_one(domain: Slink.Links, authorize?: false)
    end

    test "can remove a link from their collection", %{conn: conn} do
      author = Fixtures.admin_user_fixture("home-remover-author@example.com")
      user = Fixtures.user_fixture("home-remover@example.com")
      link = Fixtures.link_fixture(author, %{title: "Temporary"})
      user_link = Fixtures.collect_fixture(user, link)

      {:ok, view, _html} = signed_in(conn, user) |> live(~p"/?#{[tab: "library"]}")

      assert has_element?(view, "#links-#{user_link.id}")

      view |> element("#uncollect-#{user_link.id}") |> render_click()

      refute has_element?(view, "#links-#{user_link.id}")
      assert has_element?(view, "#home-empty")

      assert {:ok, nil} =
               UserLink
               |> Ash.Query.filter(link_id == ^link.id and user_id == ^user.id)
               |> Ash.read_one(domain: Slink.Links, authorize?: false)
    end

    test "an invalid tab falls back to the public feed", %{conn: conn} do
      author = Fixtures.admin_user_fixture("home-tab-author@example.com")
      user = Fixtures.user_fixture("home-tab@example.com")
      link = Fixtures.link_fixture(author, %{title: "Fallback link"})

      {:ok, view, _html} = signed_in(conn, user) |> live(~p"/?tab=unknown")

      assert has_element?(view, "#links-#{link.id}")
      refute has_element?(view, "#home-tab-library[aria-current=\"page\"]")
    end
  end

  defp signed_in(conn, user) do
    conn
    |> init_test_session(%{})
    |> AshAuthentication.Plug.Helpers.store_in_session(user)
  end
end
