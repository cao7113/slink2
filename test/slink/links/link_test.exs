defmodule Slink.Links.LinkTest do
  use Slink.DataCase, async: false

  require Ash.Query

  alias Slink.Links.Link
  alias Slink.Links.Site
  alias Slink.Links.UserLink
  alias Slink.LinksFixtures, as: Fixtures

  describe "create" do
    test "requires submission eligibility or administrator access" do
      user = Fixtures.user_fixture("plain@example.com")

      assert {:error, %Ash.Error.Forbidden{}} =
               Link
               |> Ash.Changeset.for_create(
                 :submit,
                 %{url: Fixtures.unique_url(), title: "Not allowed"},
                 actor: user
               )
               |> Ash.create(domain: Slink.Links, actor: user, authorize?: true)

      assert {:error, %Ash.Error.Forbidden{}} =
               Link
               |> Ash.Changeset.for_create(:submit, %{
                 url: Fixtures.unique_url(),
                 title: "Anonymous"
               })
               |> Ash.create(domain: Slink.Links, authorize?: true)
    end

    test "administrators may submit without an eligibility grant" do
      admin = Fixtures.admin_user_fixture("create-admin@example.com")

      link = Fixtures.link_fixture(admin)
      assert link.submitter_id == admin.id
    end

    test "stores a normalized key, derives the site, and attaches tags" do
      user = Fixtures.eligible_user_fixture("submitter@example.com")

      link =
        Fixtures.link_fixture(user, %{
          url: "https://www.example.com/articles/1/?utm_source=news#intro",
          title: "Article",
          desc: "Shared description",
          tag_names: ["Elixir", " phoenix ", "elixir"]
        })

      assert link.submitter_id == user.id
      assert link.last_editor_id == user.id
      assert link.visibility == :public
      assert link.url_key == "https://example.com/articles/1"

      site = Ash.get!(Site, link.site_id, domain: Slink.Links, authorize?: false)
      assert site.host == "example.com"
      assert site.name == "example.com"
      assert site.url == "https://example.com"

      link = Fixtures.reload_link(link, [:tags])
      assert Enum.sort(Enum.map(link.tags, &to_string(&1.name))) == ["Elixir", "phoenix"]
    end

    test "normalized URL keys are globally unique" do
      user = Fixtures.eligible_user_fixture("unique@example.com")

      link =
        Fixtures.link_fixture(user, %{
          url: "https://example.com/article?utm_source=a#x"
        })

      assert {:error, %Ash.Error.Invalid{}} =
               Link
               |> Ash.Changeset.for_create(
                 :submit,
                 %{url: "https://example.com/article/", title: "Duplicate"},
                 actor: user
               )
               |> Ash.create(domain: Slink.Links, actor: user, authorize?: true)

      ids =
        Link
        |> Ash.read!(domain: Slink.Links, authorize?: false)
        |> Enum.map(& &1.id)

      assert ids == [link.id]
    end

    test "derives a title when none is given" do
      user = Fixtures.eligible_user_fixture("derive-title@example.com")

      link =
        Fixtures.link_fixture(user, %{
          url: "https://example.com/guides/getting-started",
          title: nil
        })

      assert link.title == "Guides getting started"
    end

    test "derives a title when the given title is blank" do
      user = Fixtures.eligible_user_fixture("blank-title@example.com")

      link =
        Fixtures.link_fixture(user, %{
          url: "https://example.com/guides/getting-started",
          title: "   "
        })

      assert link.title == "Guides getting started"
    end

    test "keeps a user-provided title" do
      user = Fixtures.eligible_user_fixture("own-title@example.com")

      link =
        Fixtures.link_fixture(user, %{
          url: "https://example.com/guides/getting-started",
          title: "My own title"
        })

      assert link.title == "My own title"
    end
  end

  describe "read policies" do
    test "private links are hidden from guests and other users" do
      alice = Fixtures.eligible_user_fixture("alice-read@example.com")
      bob = Fixtures.user_fixture("bob-read@example.com")
      admin = Fixtures.admin_user_fixture("admin-read@example.com")

      public = Fixtures.link_fixture(alice, %{title: "Public"})

      private =
        Fixtures.link_fixture(alice, %{
          title: "Private",
          visibility: :private
        })

      assert {:ok, %Link{id: public_id}} = read_link(public, nil)
      assert public_id == public.id

      assert {:ok, nil} = read_link(private, nil)
      assert {:ok, nil} = read_link(private, bob)
      assert {:ok, %Link{id: private_id}} = read_link(private, alice)
      assert private_id == private.id
      assert {:ok, %Link{id: private_id}} = read_link(private, admin)
      assert private_id == private.id
    end

    test "read_public and read_owned apply their filters" do
      alice = Fixtures.eligible_user_fixture("alice-filter@example.com")
      bob = Fixtures.user_fixture("bob-filter@example.com")

      public = Fixtures.link_fixture(alice)
      private = Fixtures.link_fixture(alice, %{visibility: :private})

      public_ids =
        Link
        |> Ash.read!(
          domain: Slink.Links,
          action: :read_public,
          actor: bob,
          authorize?: true
        )
        |> Enum.map(& &1.id)

      assert public_ids == [public.id]

      owned_ids =
        Link
        |> Ash.read!(
          domain: Slink.Links,
          action: :read_owned,
          actor: alice,
          authorize?: true
        )
        |> Enum.map(& &1.id)
        |> Enum.sort()

      assert owned_ids == Enum.sort([public.id, private.id])
    end
  end

  describe "editing" do
    test "shared fields can only be edited by the submitter or an administrator" do
      alice = Fixtures.eligible_user_fixture("alice-edit@example.com")
      bob = Fixtures.user_fixture("bob-edit@example.com")
      admin = Fixtures.admin_user_fixture("admin-edit@example.com")

      link = Fixtures.link_fixture(alice)

      assert {:error, _error} =
               update_link(link, :update_link, %{title: "Hijacked"}, bob)

      assert {:ok, updated} =
               update_link(link, :update_link, %{title: "Updated"}, alice)

      assert updated.title == "Updated"
      assert updated.last_editor_id == alice.id

      assert {:ok, admin_updated} =
               update_link(link, :update_link, %{title: "Admin edit"}, admin)

      assert admin_updated.last_editor_id == admin.id
    end

    test "public to private is blocked while another user has collected the link" do
      alice = Fixtures.eligible_user_fixture("alice-private@example.com")
      bob = Fixtures.user_fixture("bob-private@example.com")
      admin = Fixtures.admin_user_fixture("admin-private@example.com")

      link = Fixtures.link_fixture(alice)
      collection = Fixtures.collect_fixture(bob, link)

      assert {:error, %Ash.Error.Invalid{}} =
               update_link(link, :change_visibility, %{visibility: :private}, alice)

      assert Fixtures.reload_link(link).visibility == :public

      assert {:error, %Ash.Error.Invalid{}} =
               update_link(link, :change_visibility, %{visibility: :private}, admin)

      assert {:ok, %UserLink{id: collection_id}} = read_collection(link, bob, bob)
      assert collection_id == collection.id
      assert :ok = uncollect(collection_id, bob)
      assert {:ok, %UserLink{collected_at: nil}} = read_collection(link, bob, bob)

      assert {:ok, %Link{visibility: :private}} =
               update_link(link, :change_visibility, %{visibility: :private}, alice)

      assert {:ok, nil} = read_link(link, bob)
      assert {:ok, %Link{visibility: :private}} = read_link(link, alice)
    end

    test "a pin without collection does not block making a link private" do
      alice = Fixtures.eligible_user_fixture("alice-pin-visibility@example.com")
      bob = Fixtures.user_fixture("bob-pin-visibility@example.com")
      link = Fixtures.link_fixture(alice)
      _pin = Fixtures.pin_fixture(bob, link)

      assert {:ok, %Link{visibility: :private}} =
               update_link(link, :change_visibility, %{visibility: :private}, alice)

      assert {:ok, %UserLink{collected_at: nil, pinned_at: %DateTime{}}} =
               read_collection(link, bob, bob)
    end

    test "non-submitters cannot change visibility" do
      alice = Fixtures.eligible_user_fixture("alice-vis@example.com")
      bob = Fixtures.user_fixture("bob-vis@example.com")

      link = Fixtures.link_fixture(alice)

      assert {:error, _error} =
               update_link(link, :change_visibility, %{visibility: :private}, bob)

      assert Fixtures.reload_link(link).visibility == :public
    end

    test "set_tags replaces the tag set and is submitter-only" do
      alice = Fixtures.eligible_user_fixture("alice-tags@example.com")
      bob = Fixtures.user_fixture("bob-tags@example.com")

      link = Fixtures.link_fixture(alice, %{tag_names: ["old"]})

      assert {:error, _error} =
               update_link(link, :set_tags, %{tag_names: ["hijack"]}, bob)

      assert {:ok, updated} =
               update_link(link, :set_tags, %{tag_names: ["new", "fresh"]}, alice)

      assert updated.last_editor_id == alice.id

      link = Fixtures.reload_link(link, [:tags])
      assert Enum.sort(Enum.map(link.tags, &to_string(&1.name))) == ["fresh", "new"]

      # The same tag name is shared across links.
      second = Fixtures.link_fixture(alice, %{tag_names: ["new"]})
      second = Fixtures.reload_link(second, [:tags])
      shared_tag_id = hd(second.tags).id

      assert Enum.any?(link.tags, &(&1.id == shared_tag_id))
    end
  end

  describe "read ordering" do
    test "read actions default to most recently updated first" do
      alice = Fixtures.eligible_user_fixture("alice-order@example.com")

      first = Fixtures.link_fixture(alice, %{url: "https://example.com/order/1"})
      second = Fixtures.link_fixture(alice, %{url: "https://example.com/order/2"})
      third = Fixtures.link_fixture(alice, %{url: "https://example.com/order/3"})

      expected = [third.id, second.id, first.id]

      assert read_ids(:read, nil) == expected
      assert read_ids(:read_public, alice) == expected
      assert read_ids(:read_owned, alice) == expected
    end

    test "an explicit caller sort overrides the default" do
      alice = Fixtures.eligible_user_fixture("alice-order-override@example.com")

      first = Fixtures.link_fixture(alice, %{url: "https://example.com/order/1"})
      second = Fixtures.link_fixture(alice, %{url: "https://example.com/order/2"})
      third = Fixtures.link_fixture(alice, %{url: "https://example.com/order/3"})

      ids =
        Link
        |> Ash.Query.sort(inserted_at: :asc, id: :asc)
        |> Ash.read!(domain: Slink.Links, authorize?: false)
        |> Enum.map(& &1.id)

      assert ids == [first.id, second.id, third.id]
    end
  end

  defp read_ids(action, actor) do
    Link
    |> Ash.read!(domain: Slink.Links, action: action, actor: actor, authorize?: false)
    |> Enum.map(& &1.id)
  end

  defp read_link(link, actor) do
    Link
    |> Ash.Query.filter(id == ^link.id)
    |> Ash.read_one(domain: Slink.Links, actor: actor, authorize?: true)
  end

  defp update_link(link, action, params, actor) do
    link
    |> Ash.Changeset.for_update(action, params, actor: actor)
    |> Ash.update(domain: Slink.Links, actor: actor, authorize?: true)
  end

  defp read_collection(link, owner, reader) do
    UserLink
    |> Ash.Query.filter(link_id == ^link.id and user_id == ^owner.id)
    |> Ash.read_one(domain: Slink.Links, actor: reader, authorize?: true)
  end

  defp uncollect(user_link_id, actor) do
    user_link = Ash.get!(UserLink, user_link_id, domain: Slink.Links, authorize?: false)

    case user_link
         |> Ash.Changeset.for_update(:uncollect, %{}, actor: actor)
         |> Ash.update(domain: Slink.Links, actor: actor, authorize?: true) do
      {:ok, _user_link} -> :ok
      {:error, error} -> {:error, error}
    end
  end
end
