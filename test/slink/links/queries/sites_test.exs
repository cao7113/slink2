defmodule Slink.Links.Queries.SitesTest do
  use Slink.DataCase, async: false

  alias Slink.Links.Queries.Sites
  alias Slink.LinksFixtures, as: Fixtures
  alias Slink.Repo

  test "counts distinct readable links and excludes private links from guests" do
    author = Fixtures.eligible_user_fixture("site-summary-guest@example.com")
    _first = Fixtures.link_on_host_fixture(author, "shared.example")
    _second = Fixtures.link_on_host_fixture(author, "shared.example")
    _other = Fixtures.link_on_host_fixture(author, "other.example")
    _private = Fixtures.link_on_host_fixture(author, "secret.example", %{visibility: :private})

    assert {:ok, summaries} = Sites.list(nil)

    assert Enum.find(summaries.hot, &(&1.host == "shared.example")).link_count == 2
    assert Enum.map(summaries.hot, & &1.host) == ["shared.example", "other.example"]
    refute Enum.any?(summaries.hot, &(&1.host == "secret.example"))
  end

  test "signed-in users count their private links but not another user's private links" do
    alice = Fixtures.eligible_user_fixture("site-summary-alice@example.com")
    bob = Fixtures.eligible_user_fixture("site-summary-bob@example.com")

    _public = Fixtures.link_on_host_fixture(bob, "public.example")

    _alice_private =
      Fixtures.link_on_host_fixture(alice, "alice-private.example", %{visibility: :private})

    _bob_private =
      Fixtures.link_on_host_fixture(bob, "bob-private.example", %{visibility: :private})

    assert {:ok, summaries} = Sites.list(alice)

    assert Enum.any?(summaries.hot, &(&1.host == "public.example" and &1.link_count == 1))
    assert Enum.any?(summaries.hot, &(&1.host == "alice-private.example" and &1.link_count == 1))
    refute Enum.any?(summaries.hot, &(&1.host == "bob-private.example"))
  end

  test "latest sites sort by the newest readable link submission" do
    author = Fixtures.eligible_user_fixture("site-summary-latest@example.com")
    older = Fixtures.link_on_host_fixture(author, "earlier.example")
    newer = Fixtures.link_on_host_fixture(author, "later.example")

    earlier = ~U[2025-01-01 00:00:00.000000Z]
    later = ~U[2025-02-01 00:00:00.000000Z]

    Repo.query!("UPDATE links SET inserted_at = $1 WHERE id = $2", [
      earlier,
      Ecto.UUID.dump!(older.id)
    ])

    Repo.query!("UPDATE links SET inserted_at = $1 WHERE id = $2", [
      later,
      Ecto.UUID.dump!(newer.id)
    ])

    assert {:ok, summaries} = Sites.list(nil)
    assert Enum.map(summaries.latest, & &1.host) == ["later.example", "earlier.example"]
    assert Enum.at(summaries.latest, 0).latest_at == later
  end

  test "site lists are capped at fifteen entries" do
    author = Fixtures.eligible_user_fixture("site-summary-limit@example.com")

    for index <- 1..16 do
      host = "site-#{String.pad_leading(to_string(index), 2, "0")}.example"
      Fixtures.link_on_host_fixture(author, host)
    end

    assert {:ok, summaries} = Sites.list(nil)
    assert length(summaries.hot) == 15
    assert length(summaries.latest) == 15

    assert Enum.map(summaries.hot, & &1.host) ==
             for(
               index <- 1..15,
               do: "site-#{String.pad_leading(to_string(index), 2, "0")}.example"
             )
  end
end
