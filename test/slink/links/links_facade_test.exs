defmodule Slink.LinksFacadeTest do
  use Slink.DataCase, async: false

  alias Slink.Links
  alias Slink.Links.Link
  alias Slink.Links.Url
  alias Slink.LinksFixtures, as: Fixtures

  describe "Slink.Links facade" do
    test "ensure_link_by_url and find_link_by_url" do
      user = Fixtures.eligible_user_fixture("facade-submit@example.com")
      url = Fixtures.unique_url()

      assert {:ok, link, :created} =
               Links.ensure_link_by_url(user, url, %{title: "Facade Submit"})

      assert link.id
      assert link.title == "Facade Submit"

      assert {:ok, found} = Links.find_link_by_url(user, url)
      assert found.id == link.id
    end

    test "submit_link/2 creates from a raw URL with default params" do
      user = Fixtures.eligible_user_fixture("facade-submit-raw@example.com")
      url = Fixtures.unique_url()

      assert {:ok, %Link{url: ^url, title: title}} = Links.submit_link(user, url)
      assert title != ""
    end

    test "submit_link/3 creates and is not idempotent" do
      user = Fixtures.eligible_user_fixture("facade-submit-once@example.com")
      url = Fixtures.unique_url()

      assert {:ok, %Link{}} = Links.submit_link(user, url, %{title: "Only once"})
      assert {:error, _error} = Links.submit_link(user, url, %{title: "Again"})
    end

    test "submit_link/3 rejects an invalid URL" do
      user = Fixtures.eligible_user_fixture("facade-submit-invalid@example.com")

      assert {:error, %Ash.Error.Changes.InvalidAttribute{}} =
               Links.submit_link(user, "file:///tmp/secret.txt")
    end

    test "submit_link/3 reuses an already parsed URL" do
      user = Fixtures.eligible_user_fixture("facade-parsed@example.com")
      assert {:ok, parsed} = Url.parse(Fixtures.unique_url())

      # A key that would not be produced by parsing again proves the action
      # trusts the struct handed over in the changeset context.
      injected = %Url{parsed | key: "injected:" <> parsed.key}

      assert {:ok, link} = Links.submit_link(user, injected, %{title: "Parsed submit"})
      assert link.url == parsed.raw
      assert link.url_key == injected.key
    end

    test "PrepareUrl parses the attribute when the context does not match it" do
      user = Fixtures.eligible_user_fixture("facade-context-mismatch@example.com")
      assert {:ok, parsed} = Url.parse("https://example.com/other")

      {:ok, link} =
        Link
        |> Ash.Changeset.for_create(
          :submit,
          %{url: "https://Example.com/Mismatch/", title: "Mismatch"},
          actor: user
        )
        |> Ash.Changeset.put_context(:parsed_url, parsed)
        |> Ash.create(domain: Slink.Links, actor: user)

      # The context describes a different input, so the attribute wins.
      assert link.url == "https://Example.com/Mismatch/"
      assert link.url_key == "https://example.com/Mismatch"
    end

    test "collect_link and uncollect by link_id and user_link_id" do
      author = Fixtures.eligible_user_fixture("facade-author@example.com")
      user = Fixtures.user_fixture("facade-collector@example.com")
      link = Fixtures.link_fixture(author)

      # collect_link
      assert {:ok, user_link} = Links.collect_link(user, link.id, personal_note: "My note")
      assert user_link.link_id == link.id
      assert user_link.personal_note == "My note"

      # uncollect by link_id (idempotent)
      assert :ok = Links.uncollect(user, link.id)
      assert :ok = Links.uncollect(user, link.id)

      # re-collect and uncollect by user_link_id
      assert {:ok, user_link2} = Links.collect_link(user, link.id)
      assert :ok = Links.uncollect(user, user_link2.id)
    end

    test "update_user_link updates user's personal note and title" do
      author = Fixtures.eligible_user_fixture("facade-owner@example.com")
      user = Fixtures.user_fixture("facade-note-user@example.com")
      link = Fixtures.link_fixture(author)

      {:ok, _} = Links.collect_link(user, link.id)

      assert {:ok, updated} =
               Links.update_user_link(user, link.id, %{
                 title: "Custom Title",
                 personal_note: "Updated note"
               })

      assert updated.title == "Custom Title"
      assert updated.personal_note == "Updated note"
    end

    test "update_link updates shared attributes and tags" do
      admin = Fixtures.admin_user_fixture("facade-admin@example.com")
      link = Fixtures.link_fixture(admin, %{title: "Old Title"})

      assert {:ok, updated} =
               Links.update_link(admin, link.id, %{
                 title: "New Title",
                 desc: "New Desc",
                 tag_names: ["elixir", "ash"]
               })

      assert updated.title == "New Title"
      assert updated.desc == "New Desc"

      assert {:ok, %{tags: tags}} = Ash.load(updated, :tags, domain: Links)
      assert tags |> Enum.map(&to_string(&1.name)) |> Enum.sort() == ["ash", "elixir"]
    end

    test "update_link accepts a %Link{} and leaves tags untouched without :tag_names" do
      admin = Fixtures.admin_user_fixture("facade-admin-ref@example.com")
      link = Fixtures.link_fixture(admin, %{tag_names: ["keep"]})

      assert {:ok, updated} = Links.update_link(admin, link, %{title: "Via Struct"})
      assert updated.title == "Via Struct"

      assert {:ok, %{tags: tags}} = Ash.load(updated, :tags, domain: Links)
      assert tags |> Enum.map(&to_string(&1.name)) == ["keep"]
    end
  end
end
