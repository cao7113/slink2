defmodule Slink.Links.Queries.FeedTest do
  use Slink.DataCase, async: false

  alias Slink.Links.Link
  alias Slink.Links.Queries.Feed
  alias Slink.Links.Queries.FeedItem
  alias Slink.LinksFixtures, as: Fixtures
  alias Slink.Repo

  defp ids(items), do: items |> Enum.map(& &1.id) |> Enum.sort()

  defp feed!(actor, params), do: feed!(actor, params, [])

  defp feed!(actor, params, opts) do
    assert {:ok, items, more?} = Feed.page(actor, params, opts)
    {items, more?}
  end

  describe "scope: all" do
    test "a guest sees only public links" do
      author = Fixtures.eligible_user_fixture("feed-guest-author@example.com")
      public = Fixtures.link_fixture(author, %{title: "Public"})
      private = Fixtures.link_fixture(author, %{title: "Private", visibility: :private})

      {items, false} = feed!(nil, %{scope: :all})

      assert ids(items) == [public.id]
      refute Enum.any?(items, &(&1.id == private.id))
      assert Enum.all?(items, &(&1.private? == false))
    end

    test "includes own private links and others' public links, but not their private" do
      alice = Fixtures.eligible_user_fixture("feed-alice@example.com")
      bob = Fixtures.eligible_user_fixture("feed-bob@example.com")

      alice_public = Fixtures.link_fixture(alice, %{title: "Alice public"})

      alice_private =
        Fixtures.link_fixture(alice, %{title: "Alice private", visibility: :private})

      bob_public = Fixtures.link_fixture(bob, %{title: "Bob public"})
      bob_private = Fixtures.link_fixture(bob, %{title: "Bob private", visibility: :private})

      {alice_items, _more?} = feed!(alice, %{scope: :all})
      assert ids(alice_items) == Enum.sort([alice_public.id, alice_private.id, bob_public.id])

      private_item = Enum.find(alice_items, &(&1.id == alice_private.id))

      assert private_item.private?
      assert private_item.mine?

      {bob_items, _more?} = feed!(bob, %{scope: :all})
      assert ids(bob_items) == Enum.sort([alice_public.id, bob_public.id, bob_private.id])
    end
  end

  describe "scope: mine" do
    test "returns only the actor's submissions, private included" do
      alice = Fixtures.eligible_user_fixture("feed-mine-alice@example.com")
      bob = Fixtures.eligible_user_fixture("feed-mine-bob@example.com")

      alice_link = Fixtures.link_fixture(alice, %{title: "Alice link"})

      alice_private =
        Fixtures.link_fixture(alice, %{title: "Alice private", visibility: :private})

      _bob_link = Fixtures.link_fixture(bob, %{title: "Bob link"})

      {items, _more?} = feed!(alice, %{scope: :mine})

      assert ids(items) == Enum.sort([alice_link.id, alice_private.id])
      assert Enum.all?(items, & &1.mine?)
    end

    test "guests fall back to all" do
      author = Fixtures.eligible_user_fixture("feed-mine-guest@example.com")
      public = Fixtures.link_fixture(author, %{title: "Public"})
      _private = Fixtures.link_fixture(author, %{title: "Private", visibility: :private})

      {items, _more?} = feed!(nil, %{scope: :mine})

      assert ids(items) == [public.id]
    end

    test "read_feed itself degrades identity scopes for a guest (9.3 #1)" do
      author = Fixtures.eligible_user_fixture("feed-read-feed-guest@example.com")
      public = Fixtures.link_fixture(author, %{title: "Public"})
      _private = Fixtures.link_fixture(author, %{title: "Private", visibility: :private})

      query = Ash.Query.for_read(Link, :read_feed, %{scope: :mine})

      assert {:ok, links} = Ash.read(query, domain: Slink.Links, actor: nil)
      assert Enum.map(links, & &1.id) == [public.id]
    end
  end

  describe "scope: collected and uncollected" do
    test "collected returns only the actor's collections" do
      author = Fixtures.eligible_user_fixture("feed-collected-author@example.com")
      user = Fixtures.user_fixture("feed-collected-user@example.com")

      collected = Fixtures.link_fixture(author, %{title: "Collected"})
      not_collected = Fixtures.link_fixture(author, %{title: "Not collected"})
      _user_link = Fixtures.collect_fixture(user, collected)
      _pin = Fixtures.pin_fixture(user, not_collected)

      {items, _more?} = feed!(user, %{scope: :collected})

      assert ids(items) == [collected.id]
      refute Enum.any?(items, &(&1.id == not_collected.id))
      assert Enum.all?(items, & &1.collected?)
      assert Enum.all?(items, &is_binary(&1.my_user_link_id))
    end

    test "collected includes the submitter's own collected private link" do
      alice = Fixtures.eligible_user_fixture("feed-collected-private@example.com")
      private = Fixtures.link_fixture(alice, %{title: "Private", visibility: :private})
      _user_link = Fixtures.collect_fixture(alice, private)

      {items, _more?} = feed!(alice, %{scope: :collected})

      assert ids(items) == [private.id]
      assert Enum.all?(items, &(&1.private? and &1.mine?))
    end

    test "uncollected and collected are complementary for the same actor (I6)" do
      author = Fixtures.eligible_user_fixture("feed-complement-author@example.com")
      user = Fixtures.user_fixture("feed-complement-user@example.com")

      first = Fixtures.link_fixture(author, %{title: "First"})
      second = Fixtures.link_fixture(author, %{title: "Second"})
      third = Fixtures.link_fixture(author, %{title: "Third"})
      _user_link = Fixtures.collect_fixture(user, second)
      _pin = Fixtures.pin_fixture(user, third)

      {all, _more?} = feed!(user, %{scope: :all})
      {collected, _more?} = feed!(user, %{scope: :collected})
      {uncollected, _more?} = feed!(user, %{scope: :uncollected})

      assert ids(collected) == [second.id]
      assert ids(uncollected) == Enum.sort([first.id, third.id])
      assert Enum.any?(uncollected, &(&1.id == third.id and not &1.collected? and &1.pinned?))
      assert Enum.sort(ids(collected) ++ ids(uncollected)) == ids(all)
    end
  end

  describe "scope: pinned" do
    test "returns this user's pinned links by pinned_at descending, including uncollected links" do
      author = Fixtures.eligible_user_fixture("feed-pinned-author@example.com")
      user = Fixtures.user_fixture("feed-pinned-user@example.com")
      other = Fixtures.user_fixture("feed-pinned-other@example.com")
      older = Fixtures.link_fixture(author, %{title: "Older pin"})
      newer = Fixtures.link_fixture(author, %{title: "Newer pin"})
      not_pinned = Fixtures.link_fixture(author, %{title: "Not pinned"})

      _older_pin =
        Fixtures.pin_fixture(user, older, %{pinned_at: ~U[2026-01-01 00:00:00.000000Z]})

      _newer_pin =
        Fixtures.pin_fixture(user, newer, %{pinned_at: ~U[2026-02-01 00:00:00.000000Z]})

      _other_pin = Fixtures.pin_fixture(other, not_pinned)

      {items, false} = feed!(user, %{scope: :pinned})

      assert Enum.map(items, & &1.id) == [newer.id, older.id]
      assert Enum.all?(items, &(&1.pinned? and not &1.collected?))

      assert Enum.map(items, & &1.timestamp) == [
               ~U[2026-02-01 00:00:00.000000Z],
               ~U[2026-01-01 00:00:00.000000Z]
             ]
    end

    test "guests fall back to all" do
      author = Fixtures.eligible_user_fixture("feed-pinned-guest-author@example.com")
      link = Fixtures.link_fixture(author, %{title: "Visible"})

      {items, false} = feed!(nil, %{scope: :pinned})

      assert ids(items) == [link.id]
    end
  end

  describe "personal layer isolation" do
    test "another user's collection and note never leak into the feed" do
      author = Fixtures.eligible_user_fixture("feed-privacy-author@example.com")
      collector = Fixtures.user_fixture("feed-privacy-collector@example.com")
      viewer = Fixtures.user_fixture("feed-privacy-viewer@example.com")

      link = Fixtures.link_fixture(author, %{title: "Shared title"})

      _collector_link =
        Fixtures.collect_fixture(collector, link, %{
          title: "Collector private title",
          personal_note: "Collector private note"
        })

      {items, _more?} = feed!(viewer, %{scope: :all})
      item = Enum.find(items, &(&1.id == link.id))

      refute item.collected?
      assert item.my_user_link_id == nil
      assert item.my_title == nil
      assert item.my_note == nil
      assert item.display_note == nil
      assert item.display_title == "Shared title"
    end
  end

  describe "FeedItem mapping and sorting" do
    test "derives display fields and timestamps for a collected row" do
      author = Fixtures.eligible_user_fixture("feed-item-author@example.com")
      user = Fixtures.user_fixture("feed-item-user@example.com")

      link = Fixtures.link_fixture(author, %{title: "Shared title", desc: "Shared description"})

      _user_link =
        Fixtures.collect_fixture(user, link, %{
          title: "My title",
          personal_note: "Why I saved it"
        })

      {items, _more?} = feed!(user, %{scope: :collected})
      item = hd(items)

      assert %FeedItem{} = item
      assert item.link.id == link.id
      assert item.my_title == "My title"
      assert item.my_note == "Why I saved it"
      assert item.display_title == "My title"
      assert item.display_note == "Why I saved it"
      assert item.collected?
      refute item.pinned?
      refute item.mine?
      refute item.private?
      assert item.timestamp == item.my_collected_at
      assert item.link.desc == "Shared description"
    end

    test "falls back to the shared title when there is no personal title" do
      author = Fixtures.eligible_user_fixture("feed-fallback-author@example.com")
      user = Fixtures.user_fixture("feed-fallback-user@example.com")
      link = Fixtures.link_fixture(author, %{title: "Shared title"})
      _user_link = Fixtures.collect_fixture(user, link)

      {items, _more?} = feed!(user, %{scope: :collected})
      item = hd(items)

      assert item.display_title == "Shared title"
      assert item.display_note == nil
    end

    test "sort=collected orders by collected_at descending" do
      author = Fixtures.eligible_user_fixture("feed-sort-author@example.com")
      user = Fixtures.user_fixture("feed-sort-user@example.com")

      older = Fixtures.link_fixture(author, %{title: "Older"})
      newer = Fixtures.link_fixture(author, %{title: "Newer"})

      _older_link =
        Fixtures.collect_fixture(user, older, %{
          collected_at: ~U[2026-01-01 00:00:00.000000Z]
        })

      _newer_link =
        Fixtures.collect_fixture(user, newer, %{
          collected_at: ~U[2026-02-01 00:00:00.000000Z]
        })

      {items, _more?} = feed!(user, %{scope: :collected, sort: :collected})

      assert Enum.map(items, & &1.id) == [newer.id, older.id]
      assert Enum.all?(items, &(&1.timestamp == &1.my_collected_at))

      {ascending, _more?} =
        feed!(user, %{scope: :collected, sort: :collected, direction: :asc})

      assert Enum.map(ascending, & &1.id) == [older.id, newer.id]
    end

    test "sort=pinned orders by pinned_at descending" do
      author = Fixtures.eligible_user_fixture("feed-sort-pinned-author@example.com")
      user = Fixtures.user_fixture("feed-sort-pinned-user@example.com")
      older = Fixtures.link_fixture(author, %{title: "Older"})
      newer = Fixtures.link_fixture(author, %{title: "Newer"})

      Fixtures.pin_fixture(user, older, %{pinned_at: ~U[2026-01-01 00:00:00.000000Z]})
      Fixtures.pin_fixture(user, newer, %{pinned_at: ~U[2026-02-01 00:00:00.000000Z]})

      {items, false} = feed!(user, %{scope: :pinned, sort: :pinned})

      assert Enum.map(items, & &1.id) == [newer.id, older.id]
      assert Enum.all?(items, &(&1.timestamp == &1.my_pinned_at))

      {ascending, false} =
        feed!(user, %{scope: :pinned, sort: :pinned, direction: :asc})

      assert Enum.map(ascending, & &1.id) == [older.id, newer.id]
    end

    test "updated and submitted sorts honor ascending direction" do
      author = Fixtures.eligible_user_fixture("feed-sort-direction-author@example.com")
      older = Fixtures.link_fixture(author, %{title: "Earlier"})
      newer = Fixtures.link_fixture(author, %{title: "Later"})
      earlier_at = ~U[2025-01-01 00:00:00.000000Z]
      later_at = ~U[2025-02-01 00:00:00.000000Z]

      Repo.query!(
        """
        UPDATE links
        SET inserted_at = $1, updated_at = $1
        WHERE id = $2
        """,
        [earlier_at, Ecto.UUID.dump!(older.id)]
      )

      Repo.query!(
        """
        UPDATE links
        SET inserted_at = $1, updated_at = $1
        WHERE id = $2
        """,
        [later_at, Ecto.UUID.dump!(newer.id)]
      )

      {updated_desc, _more?} = feed!(nil, %{sort: :updated})
      {updated_asc, _more?} = feed!(nil, %{sort: :updated, direction: :asc})
      {submitted_desc, _more?} = feed!(nil, %{sort: :submitted})
      {submitted_asc, _more?} = feed!(nil, %{sort: :submitted, direction: :asc})

      assert Enum.map(updated_desc, & &1.id) == [newer.id, older.id]
      assert Enum.map(updated_asc, & &1.id) == [older.id, newer.id]
      assert Enum.map(submitted_desc, & &1.id) == [newer.id, older.id]
      assert Enum.map(submitted_asc, & &1.id) == [older.id, newer.id]
    end

    test "collected scope supports sort=updated through the link relationship" do
      author = Fixtures.eligible_user_fixture("feed-sort-updated-author@example.com")
      user = Fixtures.user_fixture("feed-sort-updated-user@example.com")
      link = Fixtures.link_fixture(author, %{title: "Collected"})
      _user_link = Fixtures.collect_fixture(user, link)

      {items, _more?} = feed!(user, %{scope: :collected, sort: :updated})

      assert ids(items) == [link.id]
      assert hd(items).timestamp == link.updated_at
    end
  end

  describe "normalization and pagination" do
    test "invalid scope, sort, and direction fall back to defaults" do
      author = Fixtures.eligible_user_fixture("feed-invalid-author@example.com")
      user = Fixtures.user_fixture("feed-invalid-user@example.com")
      link = Fixtures.link_fixture(author, %{title: "Visible"})

      {items, _more?} =
        feed!(user, %{scope: :unknown, sort: :unknown, direction: :unknown})

      assert ids(items) == [link.id]
      assert hd(items).timestamp == link.updated_at
      assert Feed.normalize(user, %{direction: :unknown}).direction == :desc
      assert Feed.normalize(user, %{"direction" => "asc"}).direction == :asc
    end

    test "string parameters are accepted" do
      author = Fixtures.eligible_user_fixture("feed-string-author@example.com")
      link = Fixtures.link_fixture(author, %{title: "Visible"})

      {items, _more?} = feed!(nil, %{"scope" => "all", "sort" => "updated", "page" => "0"})

      assert ids(items) == [link.id]
    end

    test "more? reports the next page without repeating rows" do
      author = Fixtures.eligible_user_fixture("feed-page-author@example.com")
      created = for index <- 1..3, do: Fixtures.link_fixture(author, %{title: "Page #{index}"})

      {first_page, true} = feed!(author, %{scope: :all, page: 0}, page_size: 2)
      {second_page, false} = feed!(author, %{scope: :all, page: 1}, page_size: 2)

      assert length(first_page) == 2
      assert length(second_page) == 1
      assert Enum.sort(ids(first_page) ++ ids(second_page)) == ids(created)
    end
  end

  describe "filters" do
    test "tag filters case-insensitively" do
      author = Fixtures.eligible_user_fixture("feed-tag-author@example.com")

      tagged =
        Fixtures.tagged_link_fixture(author, ["Elixir"], %{title: "Tagged"})

      _other = Fixtures.link_fixture(author, %{title: "Untagged"})

      {items, _more?} = feed!(nil, %{tag: "elixir"})

      assert ids(items) == [tagged.id]
    end

    test "multiple tag filters require every selected tag" do
      author = Fixtures.eligible_user_fixture("feed-multiple-tags-author@example.com")

      all_tags =
        Fixtures.tagged_link_fixture(author, ["Elixir", "Phoenix"], %{title: "All tags"})

      _elixir_only = Fixtures.tagged_link_fixture(author, ["Elixir"], %{title: "Elixir only"})
      _phoenix_only = Fixtures.tagged_link_fixture(author, ["Phoenix"], %{title: "Phoenix only"})

      {items, false} = feed!(nil, %{tag: [" elixir ", "PHOENIX"]})

      assert ids(items) == [all_tags.id]
    end

    test "site filters by host and ignores case" do
      author = Fixtures.eligible_user_fixture("feed-site-author@example.com")

      github =
        Fixtures.link_on_host_fixture(author, "github.com", %{title: "GitHub"})

      _other = Fixtures.link_fixture(author, %{title: "Example"})

      {items, _more?} = feed!(nil, %{site: "GitHub.com"})

      assert ids(items) == [github.id]
    end

    test "q matches title, URL and description case-insensitively" do
      author = Fixtures.eligible_user_fixture("feed-q-author@example.com")

      title_match = Fixtures.link_fixture(author, %{title: "Elixir Patterns"})
      desc_match = Fixtures.link_fixture(author, %{title: "Other", desc: "Functional design"})

      url_match =
        Fixtures.link_fixture(author, %{
          title: "Install",
          url: "https://elixir-lang.org/install-#{System.unique_integer([:positive])}"
        })

      {title_items, _more?} = feed!(nil, %{q: "elixir patterns"})
      {desc_items, _more?} = feed!(nil, %{q: "functional"})
      {url_items, _more?} = feed!(nil, %{q: "elixir-lang"})

      assert ids(title_items) == [title_match.id]
      assert ids(desc_items) == [desc_match.id]
      assert ids(url_items) == [url_match.id]
    end

    test "collected scope applies tag, site and q through the link" do
      author = Fixtures.eligible_user_fixture("feed-collected-filter-author@example.com")
      user = Fixtures.user_fixture("feed-collected-filter-user@example.com")

      match =
        author
        |> Fixtures.tagged_link_fixture(["Elixir", "Phoenix"], %{
          title: "Elixir on GitHub",
          url: "https://github.com/example/elixir-#{System.unique_integer([:positive])}"
        })

      other = Fixtures.tagged_link_fixture(author, ["Elixir"], %{title: "Elixir elsewhere"})
      _match_link = Fixtures.collect_fixture(user, match)
      _other_link = Fixtures.collect_fixture(user, other)

      {items, _more?} =
        feed!(
          user,
          %{scope: :collected, tags: ["elixir", "phoenix"], site: "github.com", q: "github"}
        )

      assert ids(items) == [match.id]
    end

    test "blank filter params are ignored" do
      author = Fixtures.eligible_user_fixture("feed-blank-filter-author@example.com")
      first = Fixtures.link_fixture(author, %{title: "First"})
      second = Fixtures.link_fixture(author, %{title: "Second"})

      {items, _more?} = feed!(nil, %{tag: "", site: "  ", q: ""})

      assert ids(items) == Enum.sort([first.id, second.id])
    end

    test "q is trimmed and capped" do
      long = String.duplicate("a", 120)

      assert %{q: q} = Feed.normalize(nil, %{q: "  " <> long <> "  "})
      assert q == String.duplicate("a", 100)
      assert %{q: nil} = Feed.normalize(nil, %{q: "   "})
    end

    test "tag lists are trimmed and de-duplicated case-insensitively" do
      assert %{tags: ["Elixir", "Phoenix"]} =
               Feed.normalize(nil, %{tag: [" Elixir ", "elixir", "Phoenix", " "]})
    end
  end
end
