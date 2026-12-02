defmodule Slink.Links.Queries.TagsTest do
  use Slink.DataCase, async: false

  alias Slink.Links.Queries.Tags
  alias Slink.LinksFixtures, as: Fixtures
  alias Slink.Repo

  test "counts distinct readable links and excludes private links from guests" do
    author = Fixtures.eligible_user_fixture("tag-summary-guest@example.com")
    _first = Fixtures.tagged_link_fixture(author, ["Shared", "First"])
    _second = Fixtures.tagged_link_fixture(author, ["Shared"])
    _private = Fixtures.tagged_link_fixture(author, ["Secret"], %{visibility: :private})

    assert {:ok, summaries} = Tags.list(nil)

    assert Enum.find(summaries.hot, &(&1.name == "Shared")).link_count == 2
    assert Enum.find(summaries.hot, &(&1.name == "First")).link_count == 1
    refute Enum.any?(summaries.hot, &(&1.name == "Secret"))
  end

  test "signed-in users count their private links but not another user's private links" do
    alice = Fixtures.eligible_user_fixture("tag-summary-alice@example.com")
    bob = Fixtures.eligible_user_fixture("tag-summary-bob@example.com")

    _public = Fixtures.tagged_link_fixture(bob, ["Public"])

    _alice_private =
      Fixtures.tagged_link_fixture(alice, ["Alice private"], %{visibility: :private})

    _bob_private = Fixtures.tagged_link_fixture(bob, ["Bob private"], %{visibility: :private})

    assert {:ok, summaries} = Tags.list(alice)

    assert Enum.any?(summaries.hot, &(&1.name == "Public" and &1.link_count == 1))
    assert Enum.any?(summaries.hot, &(&1.name == "Alice private" and &1.link_count == 1))
    refute Enum.any?(summaries.hot, &(&1.name == "Bob private"))
  end

  test "latest tags sort by the most recent association time" do
    author = Fixtures.eligible_user_fixture("tag-summary-latest@example.com")
    _older = Fixtures.tagged_link_fixture(author, ["Earlier"])
    _newer = Fixtures.tagged_link_fixture(author, ["Later"])

    earlier = ~U[2025-01-01 00:00:00.000000Z]
    later = ~U[2025-02-01 00:00:00.000000Z]

    Repo.query!(
      """
      UPDATE link_tags AS link_tag
      SET inserted_at = $1
      FROM tags AS tag
      WHERE link_tag.tag_id = tag.id AND tag.name = $2
      """,
      [earlier, "Earlier"]
    )

    Repo.query!(
      """
      UPDATE link_tags AS link_tag
      SET inserted_at = $1
      FROM tags AS tag
      WHERE link_tag.tag_id = tag.id AND tag.name = $2
      """,
      [later, "Later"]
    )

    assert {:ok, summaries} = Tags.list(nil)
    assert Enum.map(summaries.latest, & &1.name) == ["Later", "Earlier"]
    assert Enum.at(summaries.latest, 0).latest_at == later
  end

  test "both lists are ordered deterministically and capped at twenty tags" do
    author = Fixtures.eligible_user_fixture("tag-summary-limit@example.com")
    names = for index <- 1..21, do: "tag-#{String.pad_leading(to_string(index), 2, "0")}"
    _link = Fixtures.tagged_link_fixture(author, names)

    assert {:ok, summaries} = Tags.list(nil)

    expected = names |> Enum.sort() |> Enum.take(20)
    assert length(summaries.hot) == 20
    assert length(summaries.latest) == 20
    assert Enum.map(summaries.hot, & &1.name) == expected
  end
end
