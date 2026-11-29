defmodule SlinkWeb.Api.LinksCommandsTest do
  use Slink.DataCase, async: false

  require Ash.Query

  alias Slink.Links.UserLink
  alias Slink.LinksFixtures, as: Fixtures
  alias SlinkWeb.Api.LinksCommands

  describe "collect_url action" do
    test "collects a URL and returns the flat response map" do
      user = Fixtures.eligible_user_fixture("endpoint-collect@example.com")

      assert {:ok, result} =
               run_collect(user, %{url: "https://example.com/guides/getting-started"})

      assert result.link_id
      assert result.title == "Guides getting started"
      assert result.created
      refute result.already_collected
      assert result.user_link.personal_note == nil
      assert result.user_link.title == nil
    end

    test "reports already_collected on a repeat call" do
      user = Fixtures.eligible_user_fixture("endpoint-repeat@example.com")
      url = "https://example.com/guides/getting-started"

      assert {:ok, first} = run_collect(user, %{url: url})
      assert {:ok, second} = run_collect(user, %{url: url})

      assert second.link_id == first.link_id
      refute second.created
      assert second.already_collected
      assert second.user_link.id == first.user_link.id
    end

    test "passes personal_note and private title through to UserLink" do
      user = Fixtures.eligible_user_fixture("endpoint-note@example.com")

      assert {:ok, %{link_id: link_id, user_link: user_link_info}} =
               run_collect(user, %{
                 url: "https://example.com/guides/getting-started",
                 title: "My title",
                 personal_note: "Read later"
               })

      assert user_link_info.title == "My title"
      assert user_link_info.personal_note == "Read later"

      assert {:ok, %UserLink{personal_note: "Read later", title: "My title"}} =
               UserLink
               |> Ash.Query.filter(link_id == ^link_id and user_id == ^user.id)
               |> Ash.read_one(domain: Slink.Links, authorize?: false)
    end

    test "requires an authenticated actor" do
      assert {:error, %Ash.Error.Forbidden{}} =
               run_collect(nil, %{url: "https://example.com/guides/getting-started"})
    end

    test "rejects invalid URLs" do
      user = Fixtures.eligible_user_fixture("endpoint-invalid@example.com")

      assert {:error, %Ash.Error.Invalid{} = error} = run_collect(user, %{url: "not-a-url"})
      assert Exception.message(error) =~ "not a valid URL"
    end

    test "other users' private links are not available" do
      alice = Fixtures.eligible_user_fixture("endpoint-private-owner@example.com")
      bob = Fixtures.user_fixture("endpoint-private-other@example.com")

      Fixtures.link_fixture(alice, %{
        url: "https://example.com/private/1",
        visibility: :private
      })

      assert {:error, %Ash.Error.Invalid{} = error} =
               run_collect(bob, %{url: "https://example.com/private/1"})

      assert Exception.message(error) =~ "not available"
    end
  end

  defp run_collect(actor, params) do
    LinksCommands
    |> Ash.ActionInput.for_action(:collect_url, params, actor: actor)
    |> Ash.run_action(domain: SlinkWeb.Api, actor: actor, authorize?: true)
  end
end
