defmodule Slink.Links.EnsureLinkByUrlTest do
  @moduledoc """
  Covers the "URL → Link" primitive shared by every URL entry point.

  The rules under test are the ones that used to live (or not live) in each
  caller: normalization, visibility, eligibility only on the create branch, and
  idempotency.
  """

  use Slink.DataCase, async: true

  require Ash.Query

  alias Slink.Links
  alias Slink.Links.Link
  alias Slink.Links.Url
  alias Slink.LinksFixtures, as: Fixtures

  describe "ensure_link_by_url/3" do
    test "creates the link when the URL is new" do
      user = Fixtures.eligible_user_fixture("ensure-creator@example.com")
      url = Fixtures.unique_url()

      assert {:ok, %Link{} = link, :created} = Links.ensure_link_by_url(user, url)
      assert link.url == url
      assert link.submitter_id == user.id
      assert link.last_editor_id == user.id
    end

    test "accepts an already parsed URL without re-normalizing" do
      user = Fixtures.eligible_user_fixture("ensure-parsed@example.com")
      url = Fixtures.unique_url()
      assert {:ok, parsed} = Url.parse(url)

      assert {:ok, %Link{} = link, :created} = Links.ensure_link_by_url(user, parsed)
      assert link.url == parsed.raw

      # The same struct can drive the lookup branch as-is.
      assert {:ok, %Link{id: id}, :already_existed} =
               Links.ensure_link_by_url(user, parsed)

      assert id == link.id
      assert {:ok, %Link{id: ^id}} = Links.find_link_by_url(user, parsed)
    end

    test "is idempotent: the second call reports :already_existed" do
      user = Fixtures.eligible_user_fixture("ensure-idempotent@example.com")
      url = Fixtures.unique_url()

      assert {:ok, first, :created} = Links.ensure_link_by_url(user, url, %{title: "First title"})

      assert {:ok, second, :already_existed} =
               Links.ensure_link_by_url(user, url, %{title: "Second title"})

      assert second.id == first.id
      # The existing row is reused as-is: later params never overwrite it.
      assert second.title == "First title"
      assert [%Link{}] = links_with_url(url)
    end

    test "normalizes before looking up, so URL variants collapse" do
      user = Fixtures.eligible_user_fixture("ensure-normalize@example.com")
      url = Fixtures.unique_url()

      assert {:ok, first, :created} = Links.ensure_link_by_url(user, url)

      # A trailing slash describes the same resource, so it is normalized away
      # before the lookup and reuses the row instead of inserting a second one.
      assert {:ok, second, :already_existed} = Links.ensure_link_by_url(user, url <> "/")
      assert second.id == first.id
      assert [%Link{}] = links_with_url(url)
    end

    test "finds an existing link without submission eligibility" do
      author = Fixtures.eligible_user_fixture("ensure-author@example.com")
      link = Fixtures.link_fixture(author)

      # No `allow_submit_at`: eligibility only guards creating a link.
      reader = Fixtures.user_fixture("ensure-ineligible@example.com")

      assert {:ok, found, :already_existed} = Links.ensure_link_by_url(reader, link.url)
      assert found.id == link.id
    end

    test "refuses to create a link without submission eligibility" do
      user = Fixtures.user_fixture("ensure-ineligible-create@example.com")
      url = Fixtures.unique_url()

      assert {:error, _error} = Links.ensure_link_by_url(user, url)
      assert links_with_url(url) == []
    end

    test "guests can find a link but cannot create one" do
      author = Fixtures.eligible_user_fixture("ensure-guest-author@example.com")
      link = Fixtures.link_fixture(author)

      assert {:ok, found, :already_existed} = Links.ensure_link_by_url(nil, link.url)
      assert found.id == link.id

      url = Fixtures.unique_url()

      assert {:error, _error} = Links.ensure_link_by_url(nil, url)
      assert links_with_url(url) == []
    end

    test "does not reveal another user's private link" do
      owner = Fixtures.eligible_user_fixture("ensure-private-owner@example.com")

      link =
        Fixtures.link_fixture(owner, %{visibility: :private, title: "Private title"})

      reader = Fixtures.eligible_user_fixture("ensure-private-reader@example.com")

      assert {:error, error} = Links.ensure_link_by_url(reader, link.url)
      assert inspect(error) =~ "not available"
      refute inspect(error) =~ "Private title"

      # The probe neither creates a second row nor touches the existing one.
      assert [%Link{id: id, title: "Private title"}] = links_with_url(link.url)
      assert id == link.id
    end

    test "the submitter can resolve their own private link" do
      owner = Fixtures.eligible_user_fixture("ensure-own-private@example.com")
      link = Fixtures.link_fixture(owner, %{visibility: :private})

      assert {:ok, found, :already_existed} = Links.ensure_link_by_url(owner, link.url)
      assert found.id == link.id
    end

    test "rejects an invalid URL" do
      user = Fixtures.eligible_user_fixture("ensure-invalid@example.com")

      assert {:error, error} = Links.ensure_link_by_url(user, "file:///tmp/secret.txt")
      assert inspect(error) =~ "http or https"
    end
  end

  describe "find_link_by_url/2" do
    test "returns nil for an unknown URL and the link for a known one" do
      user = Fixtures.eligible_user_fixture("find-known@example.com")
      link = Fixtures.link_fixture(user)

      assert {:ok, nil} = Links.find_link_by_url(user, Fixtures.unique_url())
      assert {:ok, %Link{id: id}} = Links.find_link_by_url(user, link.url)
      assert id == link.id
    end

    test "hides other users' private links from everyone but the submitter" do
      owner = Fixtures.eligible_user_fixture("find-private-owner@example.com")
      link = Fixtures.link_fixture(owner, %{visibility: :private})
      other = Fixtures.user_fixture("find-private-other@example.com")

      assert {:ok, nil} = Links.find_link_by_url(other, link.url)
      assert {:ok, nil} = Links.find_link_by_url(nil, link.url)
      assert {:ok, %Link{id: id}} = Links.find_link_by_url(owner, link.url)
      assert id == link.id
    end

    test "normalizes the URL before looking it up" do
      user = Fixtures.eligible_user_fixture("find-normalize@example.com")
      link = Fixtures.link_fixture(user)

      assert {:ok, %Link{id: id}} = Links.find_link_by_url(user, link.url <> "/")
      assert id == link.id

      assert {:error, _error} = Links.find_link_by_url(user, "not a url")
    end
  end

  defp links_with_url(url) do
    Link
    |> Ash.Query.filter(url == ^url)
    |> Ash.read!(domain: Slink.Links, authorize?: false)
  end
end
