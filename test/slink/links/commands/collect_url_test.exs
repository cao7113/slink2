defmodule Slink.Links.Commands.CollectUrlTest do
  use Slink.DataCase, async: false

  require Ash.Query

  alias Slink.Links.Commands.CollectUrl
  alias Slink.Links.Link
  alias Slink.LinksFixtures, as: Fixtures

  describe "run/3" do
    test "creates and collects a new link, deriving a title" do
      user = Fixtures.eligible_user_fixture("collect-api@example.com")

      assert {:ok, result} = CollectUrl.run(user, "https://example.com/guides/getting-started")

      assert result.action == :created
      assert result.title == "Guides getting started"
      assert result.url == "https://example.com/guides/getting-started"
      assert result.user_link.title == nil
      assert result.user_link.personal_note == nil
    end

    test "applies optional attributes via link_params / user_link_params" do
      user = Fixtures.eligible_user_fixture("collect-structured@example.com")

      assert {:ok, %{link_id: link_id, user_link: user_link_info, action: action}} =
               CollectUrl.run(user, "https://example.com/guides/getting-started",
                 link_params: %{
                   title: "Custom title",
                   desc: "A description",
                   tag_names: ["elixir", "phoenix"]
                 },
                 user_link_params: %{title: "My note title", personal_note: "Read later"}
               )

      assert action == :created

      link = Fixtures.reload_link(%Link{id: link_id}, [:tags])
      assert link.title == "Custom title"
      assert link.desc == "A description"
      assert link.visibility == :public
      assert Enum.sort(Enum.map(link.tags, &to_string(&1.name))) == ["elixir", "phoenix"]

      assert user_link_info.title == "My note title"
      assert user_link_info.personal_note == "Read later"
    end

    test "stores the collector's private title without changing the shared title" do
      owner = Fixtures.eligible_user_fixture("collect-owner-title@example.com")
      collector = Fixtures.user_fixture("collect-reader-title@example.com")
      url = "https://example.com/shared/title"
      shared = Fixtures.link_fixture(owner, %{url: url, title: "Shared title"})

      assert {:ok, result} =
               CollectUrl.run(collector, url, user_link_params: %{title: "My private title"})

      assert result.action == :collected
      assert result.title == "Shared title"
      assert result.user_link.title == "My private title"
      assert Fixtures.reload_link(shared).title == "Shared title"
    end

    test "link_params only apply on creation" do
      user = Fixtures.eligible_user_fixture("collect-reuse@example.com")

      assert {:ok, first} =
               CollectUrl.run(user, "https://example.com/guides/getting-started",
                 link_params: %{title: "First title"}
               )

      assert first.action == :created

      assert {:ok, second} =
               CollectUrl.run(user, "https://example.com/guides/getting-started/",
                 link_params: %{title: "Second title"}
               )

      assert second.link_id == first.link_id
      assert second.action == :already_collected
      assert second.title == "First title"
      # Shared title does not leak into the collector's private title.
      assert second.user_link.title == nil
      assert DateTime.compare(second.user_link.collected_at, first.user_link.collected_at) == :gt
    end

    test "action is :collected when collecting an existing link for the first time" do
      owner = Fixtures.eligible_user_fixture("collect-action-owner@example.com")
      collector = Fixtures.user_fixture("collect-action-reader@example.com")
      url = "https://example.com/action/collected"
      Fixtures.link_fixture(owner, %{url: url, title: "Shared"})

      assert {:ok, result} = CollectUrl.run(collector, url)

      assert result.action == :collected
    end

    test "re-collecting keeps the first personal note" do
      user = Fixtures.eligible_user_fixture("collect-note-repeat@example.com")
      url = "https://example.com/guides/getting-started"

      assert {:ok, first} =
               CollectUrl.run(user, url, user_link_params: %{personal_note: "First note"})

      assert {:ok, second} =
               CollectUrl.run(user, url, user_link_params: %{personal_note: "Second note"})

      assert second.link_id == first.link_id
      assert second.action == :already_collected
      assert second.user_link.personal_note == "First note"
      assert DateTime.compare(second.user_link.collected_at, first.user_link.collected_at) == :gt

      assert {:ok, user_link} =
               Slink.Links.UserLink
               |> Ash.Query.filter(link_id == ^first.link_id and user_id == ^user.id)
               |> Ash.read_one(domain: Slink.Links, authorize?: false)

      assert user_link.personal_note == "First note"
    end

    test "rejects unknown options" do
      user = Fixtures.eligible_user_fixture("collect-unknown@example.com")

      assert_raise ArgumentError, ~r/unknown collect options/, fn ->
        CollectUrl.run(user, "https://example.com/guides/getting-started", tittle: "typo")
      end
    end

    test "rolls back link creation when collecting fails" do
      user = Fixtures.eligible_user_fixture("collect-rollback@example.com")
      note = String.duplicate("a", 2001)

      assert {:error, %Ash.Error.Invalid{}} =
               CollectUrl.run(user, "https://example.com/guides/getting-started",
                 user_link_params: %{personal_note: note}
               )

      assert Ash.read!(Link, domain: Slink.Links, authorize?: false) == []
    end
  end
end
