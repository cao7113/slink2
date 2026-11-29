defmodule Slink.LinksFacadeTest do
  use Slink.DataCase, async: false

  alias Slink.Links
  alias Slink.LinksFixtures, as: Fixtures

  describe "Slink.Links facade" do
    test "submit_link and get_link_by_url_key" do
      user = Fixtures.eligible_user_fixture("facade-submit@example.com")
      url = Fixtures.unique_url()

      assert {:ok, link} = Links.submit_link(user, %{url: url, title: "Facade Submit"})
      assert link.id
      assert link.title == "Facade Submit"

      assert {:ok, found} = Links.get_link_by_url_key(link.url_key)
      assert found.id == link.id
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

    test "update_personal updates user's personal note and title" do
      author = Fixtures.eligible_user_fixture("facade-owner@example.com")
      user = Fixtures.user_fixture("facade-note-user@example.com")
      link = Fixtures.link_fixture(author)

      {:ok, _} = Links.collect_link(user, link.id)

      assert {:ok, updated} =
               Links.update_personal(user, link.id, %{
                 title: "Custom Title",
                 personal_note: "Updated note"
               })

      assert updated.title == "Custom Title"
      assert updated.personal_note == "Updated note"
    end

    test "update_shared updates shared attributes and tags" do
      admin = Fixtures.admin_user_fixture("facade-admin@example.com")
      link = Fixtures.link_fixture(admin, %{title: "Old Title"})

      assert {:ok, updated} =
               Links.update_shared(
                 admin,
                 link.id,
                 %{title: "New Title", desc: "New Desc"},
                 tag_names: ["elixir", "ash"]
               )

      assert updated.title == "New Title"
      assert updated.desc == "New Desc"
    end
  end
end
