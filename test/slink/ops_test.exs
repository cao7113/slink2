defmodule Slink.OpsTest do
  use Slink.DataCase, async: true

  require Ash.Query

  alias Slink.Links.Link
  alias Slink.Links.UserLink

  import Slink.LinksFixtures

  describe "collect_url/3" do
    test "submits the URL when missing, then collects it for the user" do
      email = "ops-collect@example.com"
      user = eligible_user_fixture(email)
      url = unique_url()

      assert {:ok,
              %{
                action: :created,
                link_id: link_id,
                user_link: %{collected_at: %DateTime{}}
              }} = Slink.Ops.collect_url(email, url)

      assert {:ok, %Link{id: ^link_id, submitter_id: submitter_id}} =
               Link
               |> Ash.Query.filter(url == ^url)
               |> Ash.read_one(domain: Slink.Links, authorize?: false)

      assert submitter_id == user.id

      assert {:ok, %UserLink{}} =
               UserLink
               |> Ash.Query.filter(user_id == ^user.id and link_id == ^link_id)
               |> Ash.read_one(domain: Slink.Links, authorize?: false)
    end

    test "only collects when the URL already exists" do
      owner = eligible_user_fixture("ops-collect-owner@example.com")
      collector_email = "ops-collect-second@example.com"
      _collector = eligible_user_fixture(collector_email)
      link = link_fixture(owner)

      assert {:ok, %{action: :collected, link_id: link_id}} =
               Slink.Ops.collect_url(collector_email, link.url)

      assert link_id == link.id
      assert {:ok, [_single_link]} = Ash.read(Link, domain: Slink.Links, authorize?: false)
    end
  end

  describe "submit_url/3" do
    test "creates the shared link without collecting it" do
      email = "ops-submit@example.com"
      user = eligible_user_fixture(email)
      url = unique_url()

      assert {:ok, %Link{id: link_id, submitter_id: submitter_id}, :created} =
               Slink.Ops.submit_url(email, url, %{title: "Ops submit"})

      assert submitter_id == user.id

      # Same rules as collect_url: a second submit is idempotent.
      assert {:ok, %Link{id: ^link_id}, :already_existed} =
               Slink.Ops.submit_url(email, url)

      assert {:ok, []} = Ash.read(UserLink, domain: Slink.Links, authorize?: false)

      assert {:ok, %Link{id: ^link_id}} =
               Link
               |> Ash.Query.filter(url == ^url)
               |> Ash.read_one(domain: Slink.Links, authorize?: false)
    end

    test "requires submission eligibility" do
      email = "ops-submit-ineligible@example.com"
      _user = user_fixture(email)

      assert {:error, _error} = Slink.Ops.submit_url(email, unique_url())
    end

    test "returns an error when the user does not exist" do
      assert {:error, :user_not_found} =
               Slink.Ops.submit_url("missing-ops-user@example.com", unique_url())
    end
  end
end
