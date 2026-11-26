defmodule Slink.Links.HardDeleteTest do
  use Slink.DataCase, async: false

  alias Slink.Links.Link
  alias Slink.Links.LinkTag
  alias Slink.Links.Tag
  alias Slink.Links.UserLink
  alias Slink.LinksFixtures, as: Fixtures

  test "the submitter may delete a link nobody else collected, cascading references" do
    alice = Fixtures.eligible_user_fixture("alice-delete@example.com")

    link = Fixtures.link_fixture(alice, %{tag_names: ["keep-tag"]})
    own_collection = Fixtures.collect_fixture(alice, link)

    assert :ok = destroy_link(link, alice)

    assert Ash.read!(Link, domain: Slink.Links, authorize?: false) == []
    assert Ash.read!(UserLink, domain: Slink.Links, authorize?: false) == []
    assert Ash.read!(LinkTag, domain: Slink.Links, authorize?: false) == []
    assert [_tag] = Ash.read!(Tag, domain: Slink.Links, authorize?: false)

    assert {:ok, nil} =
             Ash.get(UserLink, own_collection.id,
               domain: Slink.Links,
               authorize?: false,
               not_found_error?: false
             )
  end

  test "the submitter cannot delete a link someone else collected" do
    alice = Fixtures.eligible_user_fixture("alice-blocked-delete@example.com")
    bob = Fixtures.user_fixture("bob-blocked-delete@example.com")

    link = Fixtures.link_fixture(alice)
    Fixtures.collect_fixture(bob, link)

    assert {:error, %Ash.Error.Invalid{}} = destroy_link(link, alice)
    assert [_link] = Ash.read!(Link, domain: Slink.Links, authorize?: false)
  end

  test "administrators may delete any link, cascading collections" do
    alice = Fixtures.eligible_user_fixture("alice-admin-delete@example.com")
    bob = Fixtures.user_fixture("bob-admin-delete@example.com")
    admin = Fixtures.admin_user_fixture("admin-delete@example.com")

    link = Fixtures.link_fixture(alice, %{tag_names: ["shared"]})
    Fixtures.collect_fixture(bob, link)

    assert :ok = destroy_link(link, admin)

    assert Ash.read!(Link, domain: Slink.Links, authorize?: false) == []
    assert Ash.read!(UserLink, domain: Slink.Links, authorize?: false) == []
    assert Ash.read!(LinkTag, domain: Slink.Links, authorize?: false) == []
  end

  test "non-submitters cannot delete links" do
    alice = Fixtures.eligible_user_fixture("alice-owner-delete@example.com")
    bob = Fixtures.user_fixture("bob-owner-delete@example.com")

    link = Fixtures.link_fixture(alice)

    assert {:error, _error} = destroy_link(link, bob)
    assert [_link] = Ash.read!(Link, domain: Slink.Links, authorize?: false)
  end

  defp destroy_link(link, actor) do
    link
    |> Ash.Changeset.for_destroy(:delete, %{}, actor: actor)
    |> Ash.destroy(domain: Slink.Links, actor: actor, authorize?: true)
  end
end
