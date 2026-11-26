defmodule Slink.Links.UserLinkTest do
  use Slink.DataCase, async: false

  require Ash.Query

  alias Slink.Links.Link
  alias Slink.Links.UserLink
  alias Slink.LinksFixtures, as: Fixtures

  test "authenticated users collect public links idempotently" do
    alice = Fixtures.eligible_user_fixture("alice-collect@example.com")
    bob = Fixtures.user_fixture("bob-collect@example.com")

    link = Fixtures.link_fixture(alice)

    first = Fixtures.collect_fixture(bob, link)
    assert first.user_id == bob.id
    assert first.link_id == link.id
    assert %DateTime{} = first.favor_at

    second = Fixtures.collect_fixture(bob, link)
    assert second.id == first.id

    rows = Ash.read!(UserLink, domain: Slink.Links, authorize?: false)
    assert length(rows) == 1
  end

  test "private links cannot be collected" do
    alice = Fixtures.eligible_user_fixture("alice-private-collect@example.com")
    bob = Fixtures.user_fixture("bob-private-collect@example.com")

    link = Fixtures.link_fixture(alice, %{visibility: :private})

    assert {:error, %Ash.Error.Invalid{}} = collect(bob, link)
    assert Ash.read!(UserLink, domain: Slink.Links, authorize?: false) == []
  end

  test "guests cannot collect links" do
    alice = Fixtures.eligible_user_fixture("alice-guest-collect@example.com")
    link = Fixtures.link_fixture(alice)

    assert {:error, %Ash.Error.Forbidden{}} = collect(nil, link)
    assert Ash.read!(UserLink, domain: Slink.Links, authorize?: false) == []
  end

  test "notes are private to the owner and only the owner may remove a collection" do
    alice = Fixtures.eligible_user_fixture("alice-note@example.com")
    bob = Fixtures.user_fixture("bob-note@example.com")
    admin = Fixtures.admin_user_fixture("admin-note@example.com")

    link = Fixtures.link_fixture(alice)
    collection = Fixtures.collect_fixture(bob, link)

    assert {:ok, updated} =
             collection
             |> Ash.Changeset.for_update(
               :update_personal,
               %{personal_note: "Read this later"},
               actor: bob
             )
             |> Ash.update(domain: Slink.Links, actor: bob, authorize?: true)

    assert updated.personal_note == "Read this later"

    assert {:error, _error} =
             collection
             |> Ash.Changeset.for_update(
               :update_personal,
               %{personal_note: "Hijacked"},
               actor: alice
             )
             |> Ash.update(domain: Slink.Links, actor: alice, authorize?: true)

    assert {:ok, nil} = read_collection(link, bob, alice)
    assert {:ok, %UserLink{personal_note: "Read this later"}} = read_collection(link, bob, bob)
    assert {:ok, %UserLink{}} = read_collection(link, bob, admin)

    assert {:error, _error} =
             collection
             |> Ash.Changeset.for_destroy(:uncollect, %{}, actor: alice)
             |> Ash.destroy(domain: Slink.Links, actor: alice, authorize?: true)

    assert {:ok, %UserLink{}} = read_collection(link, bob, bob)

    assert :ok =
             collection
             |> Ash.Changeset.for_destroy(:uncollect, %{}, actor: bob)
             |> Ash.destroy(domain: Slink.Links, actor: bob, authorize?: true)

    assert {:ok, nil} = read_collection(link, bob, bob)
  end

  defp collect(actor, link) do
    UserLink
    |> Ash.Changeset.for_create(:collect, %{link_id: link.id}, actor: actor)
    |> Ash.create(domain: Slink.Links, actor: actor, authorize?: true)
  end

  defp read_collection(%Link{} = link, %{id: owner_id}, reader) do
    UserLink
    |> Ash.Query.filter(link_id == ^link.id and user_id == ^owner_id)
    |> Ash.read_one(domain: Slink.Links, actor: reader, authorize?: true)
  end
end
