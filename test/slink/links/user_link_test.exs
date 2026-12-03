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

    original_collected_at = ~U[2020-01-01 00:00:00.000000Z]
    first = Fixtures.collect_fixture(bob, link, %{collected_at: original_collected_at})
    assert first.user_id == bob.id
    assert first.link_id == link.id
    assert first.collected_at == original_collected_at

    assert {:ok, second} = UserLink.collect(bob, link.id)
    assert second.id == first.id
    assert DateTime.compare(second.collected_at, original_collected_at) == :gt

    rows = Ash.read!(UserLink, domain: Slink.Links, authorize?: false)
    assert length(rows) == 1
  end

  test "private links cannot be collected by other users" do
    alice = Fixtures.eligible_user_fixture("alice-private-collect@example.com")
    bob = Fixtures.user_fixture("bob-private-collect@example.com")

    link = Fixtures.link_fixture(alice, %{visibility: :private})

    assert {:error, %Ash.Error.Invalid{}} = collect(bob, link)
    assert Ash.read!(UserLink, domain: Slink.Links, authorize?: false) == []
  end

  test "the submitter may collect their own private link" do
    alice = Fixtures.eligible_user_fixture("alice-own-private@example.com")

    link = Fixtures.link_fixture(alice, %{visibility: :private})

    collection = Fixtures.collect_fixture(alice, link)
    assert collection.user_id == alice.id
    assert collection.link_id == link.id
  end

  test "collect/3 stores an optional personal note on first collection only" do
    alice = Fixtures.eligible_user_fixture("alice-note@example.com")
    link = Fixtures.link_fixture(alice)

    refute UserLink.collected?(alice, link.id)

    assert {:ok, first} = UserLink.collect(alice, link.id, personal_note: "First note")
    assert first.personal_note == "First note"
    assert UserLink.collected?(alice, link.id)

    assert {:ok, second} = UserLink.collect(alice, link.id, personal_note: "Second note")
    assert second.id == first.id
    assert second.personal_note == "First note"
    assert DateTime.compare(second.collected_at, first.collected_at) == :gt
  end

  test "collect/3 stores an optional private title on first collection only" do
    alice = Fixtures.eligible_user_fixture("alice-title@example.com")
    link = Fixtures.link_fixture(alice)

    assert {:ok, first} = UserLink.collect(alice, link.id, title: "My title")
    assert first.title == "My title"

    assert {:ok, second} = UserLink.collect(alice, link.id, title: "Other title")
    assert second.id == first.id
    assert second.title == "My title"
  end

  test "a pinned personal link can be collected without losing its pin" do
    alice = Fixtures.eligible_user_fixture("alice-pin-collect@example.com")
    link = Fixtures.link_fixture(alice)
    pinned_at = ~U[2026-02-01 00:00:00.000000Z]

    pinned = Fixtures.pin_fixture(alice, link, %{pinned_at: pinned_at})
    refute UserLink.collected?(alice, link.id)

    assert {:ok, collected} = UserLink.collect(alice, link.id)

    assert collected.id == pinned.id
    assert %DateTime{} = collected.collected_at
    assert collected.pinned_at == pinned_at
    assert UserLink.collected?(alice, link.id)
  end

  test "pin/2 creates a personal row without collecting the link" do
    alice = Fixtures.eligible_user_fixture("alice-pin-only@example.com")
    link = Fixtures.link_fixture(alice)

    assert {:ok, pinned} = UserLink.pin(alice, link.id)
    assert %DateTime{} = pinned.pinned_at
    assert pinned.collected_at == nil
    refute UserLink.collected?(alice, link.id)

    assert {:ok, repeated} = UserLink.pin(alice, link.id)
    assert repeated.id == pinned.id
    assert repeated.pinned_at == pinned.pinned_at
  end

  test "unpin/2 preserves collection state" do
    alice = Fixtures.eligible_user_fixture("alice-unpin@example.com")
    link = Fixtures.link_fixture(alice)
    collection = Fixtures.collect_fixture(alice, link)
    assert {:ok, pinned} = UserLink.pin(alice, link.id)

    assert :ok = UserLink.unpin(alice, link.id)
    assert {:ok, updated} = UserLink.fetch(alice, link.id)

    assert updated.id == collection.id
    assert updated.collected_at == collection.collected_at
    assert updated.pinned_at == nil
    assert pinned.id == updated.id
  end

  test "title defaults to nil and falls back to the link title" do
    alice = Fixtures.eligible_user_fixture("alice-title-nil@example.com")
    link = Fixtures.link_fixture(alice, %{title: "Shared title"})

    assert {:ok, user_link} = UserLink.collect(alice, link.id)
    assert user_link.title == nil
    assert link.title == "Shared title"
  end

  test "fetch/2 returns the collection or nil" do
    alice = Fixtures.eligible_user_fixture("alice-fetch@example.com")
    bob = Fixtures.user_fixture("bob-fetch@example.com")
    link = Fixtures.link_fixture(alice)

    assert {:ok, nil} = UserLink.fetch(bob, link.id)

    collection = Fixtures.collect_fixture(bob, link)

    assert {:ok, %UserLink{id: id}} = UserLink.fetch(bob, link.id)
    assert id == collection.id
    assert {:ok, nil} = UserLink.fetch(alice, link.id)
  end

  test "update_user_link accepts a title override" do
    alice = Fixtures.eligible_user_fixture("alice-title-update@example.com")
    link = Fixtures.link_fixture(alice)
    collection = Fixtures.collect_fixture(alice, link)

    assert {:ok, updated} =
             collection
             |> Ash.Changeset.for_update(:update_user_link, %{title: "Renamed"}, actor: alice)
             |> Ash.update(domain: Slink.Links, actor: alice, authorize?: true)

    assert updated.title == "Renamed"

    assert {:ok, cleared} =
             updated
             |> Ash.Changeset.for_update(:update_user_link, %{title: nil}, actor: alice)
             |> Ash.update(domain: Slink.Links, actor: alice, authorize?: true)

    assert cleared.title == nil
  end

  test "collected?/2 is scoped to the given actor" do
    alice = Fixtures.eligible_user_fixture("alice-collected-scope@example.com")
    bob = Fixtures.user_fixture("bob-collected-scope@example.com")
    link = Fixtures.link_fixture(alice)

    Fixtures.collect_fixture(bob, link)

    assert UserLink.collected?(bob, link.id)
    refute UserLink.collected?(alice, link.id)
  end

  test "UserLink.collect/3 rejects unknown options" do
    alice = Fixtures.eligible_user_fixture("alice-note-unknown@example.com")
    link = Fixtures.link_fixture(alice)

    assert_raise ArgumentError, ~r/unknown collect options/, fn ->
      UserLink.collect(alice, link.id, note: "typo")
    end
  end

  test "guests cannot collect links" do
    alice = Fixtures.eligible_user_fixture("alice-guest-collect@example.com")
    link = Fixtures.link_fixture(alice)

    assert {:error, %Ash.Error.Forbidden{}} = collect(nil, link)
    assert Ash.read!(UserLink, domain: Slink.Links, authorize?: false) == []
  end

  test "notes are private to the owner and only the owner may clear collection state" do
    alice = Fixtures.eligible_user_fixture("alice-note@example.com")
    bob = Fixtures.user_fixture("bob-note@example.com")
    admin = Fixtures.admin_user_fixture("admin-note@example.com")

    link = Fixtures.link_fixture(alice)
    _collection = Fixtures.collect_fixture(bob, link)
    assert {:ok, collection} = UserLink.pin(bob, link.id)

    assert {:ok, updated} =
             collection
             |> Ash.Changeset.for_update(
               :update_user_link,
               %{personal_note: "Read this later"},
               actor: bob
             )
             |> Ash.update(domain: Slink.Links, actor: bob, authorize?: true)

    assert updated.personal_note == "Read this later"

    assert {:error, _error} =
             collection
             |> Ash.Changeset.for_update(
               :update_user_link,
               %{personal_note: "Hijacked"},
               actor: alice
             )
             |> Ash.update(domain: Slink.Links, actor: alice, authorize?: true)

    assert {:ok, nil} = read_collection(link, bob, alice)
    assert {:ok, %UserLink{personal_note: "Read this later"}} = read_collection(link, bob, bob)
    assert {:ok, %UserLink{}} = read_collection(link, bob, admin)

    assert {:error, _error} =
             updated
             |> Ash.Changeset.for_update(:uncollect, %{}, actor: alice)
             |> Ash.update(domain: Slink.Links, actor: alice, authorize?: true)

    assert {:ok, %UserLink{}} = read_collection(link, bob, bob)

    assert {:ok, uncollected} =
             updated
             |> Ash.Changeset.for_update(:uncollect, %{}, actor: bob)
             |> Ash.update(domain: Slink.Links, actor: bob, authorize?: true)

    assert is_nil(uncollected.collected_at)
    assert uncollected.personal_note == "Read this later"

    assert {:ok,
            %UserLink{collected_at: nil, personal_note: "Read this later", pinned_at: pinned_at}} =
             read_collection(link, bob, bob)

    assert pinned_at == collection.pinned_at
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
