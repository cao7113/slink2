defmodule SlinkWeb.Links.CollectUrlTest do
  use SlinkWeb.ConnCase, async: false

  require Ash.Query

  import Slink.AccountsFixtures, only: [api_key_fixture: 1]
  import Slink.LinksFixtures

  alias Slink.Links.Link
  alias Slink.Links.UserLink

  @collect_path "/api/json/links/collect-url"

  describe "POST /api/json/links/collect-url" do
    test "accepts structured link and user_link params", %{conn: conn} do
      user = eligible_user_fixture("collect-structured@example.com")
      {token, _api_key} = api_key_fixture(user)
      url = unique_url()

      body =
        conn
        |> put_req_header("authorization", "Bearer #{token}")
        |> put_req_header("content-type", "application/vnd.api+json")
        |> put_req_header("accept", "application/vnd.api+json")
        |> post(
          @collect_path,
          Jason.encode!(%{
            "data" => %{
              "url" => url,
              "link" => %{"title" => "Structured title", "desc" => "Some desc"},
              "user_link" => %{"personal_note" => "My note"}
            }
          })
        )
        |> json_response(201)

      assert body["action"] == "created"
      assert body["title"] == "Structured title"

      {:ok, link_id} = Ecto.UUID.cast(body["link_id"])
      assert {:ok, %UserLink{personal_note: "My note"}} = fetch_user_link(link_id, user.id)
    end

    test "creates and collects a new URL", %{conn: conn} do
      user = eligible_user_fixture("collect-new@example.com")
      {token, _api_key} = api_key_fixture(user)
      url = unique_url()

      body = json_response(collect(conn, token, url, "Example"), 201)

      assert body["action"] == "created"
      assert body["url"] == url
      assert body["title"] == "Example"

      assert {:ok, %Link{id: link_id}} = fetch_link(body["link_id"])
      assert link_id == body["link_id"]

      assert {:ok, %UserLink{}} = fetch_user_link(link_id, user.id)
    end

    test "is idempotent for repeated collections", %{conn: conn} do
      user = eligible_user_fixture("collect-repeat@example.com")
      {token, _api_key} = api_key_fixture(user)
      url = unique_url()

      first = json_response(collect(conn, token, url, "Example"), 201)
      assert first["action"] == "created"

      second = json_response(collect(conn, token, url, "Example"), 201)
      assert second["action"] == "already_collected"
      assert second["link_id"] == first["link_id"]

      link_id = first["link_id"]
      assert [%Link{}] = links_with_id(link_id)
      assert [%UserLink{}] = user_links_for(link_id)
    end

    test "collects an existing public link without creating a duplicate", %{conn: conn} do
      author = eligible_user_fixture("collect-author@example.com")
      link = link_fixture(author)

      reader = user_fixture("collect-reader@example.com")
      {token, _api_key} = api_key_fixture(reader)

      body = json_response(collect(conn, token, link.url, "Ignored title"), 201)

      assert body["action"] == "collected"
      assert body["link_id"] == link.id
      assert body["title"] == link.title

      assert [%Link{}] = links_with_id(link.id)
      assert {:ok, %UserLink{}} = fetch_user_link(link.id, reader.id)
    end

    test "collects a previously pinned but uncollected link", %{conn: conn} do
      author = eligible_user_fixture("collect-pinned-author@example.com")
      link = link_fixture(author)

      reader = user_fixture("collect-pinned-reader@example.com")
      {token, _api_key} = api_key_fixture(reader)
      pinned = pin_fixture(reader, link)

      body = json_response(collect(conn, token, link.url, "Ignored title"), 201)

      assert body["action"] == "collected"

      assert {:ok, %UserLink{collected_at: %DateTime{}, pinned_at: pinned_at}} =
               fetch_user_link(link.id, reader.id)

      assert pinned_at == pinned.pinned_at
    end

    test "requires submission eligibility only when creating a new link", %{conn: conn} do
      user = user_fixture("collect-ineligible@example.com")
      {token, _api_key} = api_key_fixture(user)

      conn = collect(conn, token, unique_url(), "No access")

      assert %{"errors" => [%{"status" => "403"}]} = json_response(conn, 403)
      assert read_all(Link) == []
      assert read_all(UserLink) == []
    end

    test "rejects unsupported URLs", %{conn: conn} do
      user = eligible_user_fixture("collect-invalid-url@example.com")
      {token, _api_key} = api_key_fixture(user)

      conn = collect(conn, token, "file:///tmp/secret.txt", "Secret")

      assert %{"errors" => [%{"status" => "400", "code" => "invalid_attribute"}]} =
               json_response(conn, 400)

      assert read_all(Link) == []
    end

    test "does not reveal private links", %{conn: conn} do
      owner = eligible_user_fixture("collect-private-owner@example.com")
      link = link_fixture(owner, %{visibility: :private, title: "Private title"})

      reader = user_fixture("collect-private-reader@example.com")
      {token, _api_key} = api_key_fixture(reader)

      body = json_response(collect(conn, token, link.url, "Probe"), 400)

      assert [%{"code" => "invalid_attribute", "detail" => detail}] = body["errors"]
      assert detail =~ "not available"
      refute inspect(body) =~ "Private title"

      assert read_all(UserLink) == []
      assert [%Link{}] = links_with_id(link.id)
    end

    test "rejects an invalid API key", %{conn: conn} do
      conn = collect(conn, "slink_invalid", unique_url(), "Unauthorized")

      assert json_response(conn, 401) == %{"error" => "Unauthorized"}
    end

    test "forbids requests without an authenticated actor", %{conn: conn} do
      conn =
        conn
        |> put_req_header("content-type", "application/vnd.api+json")
        |> put_req_header("accept", "application/vnd.api+json")
        |> post(
          @collect_path,
          Jason.encode!(%{
            "data" => %{
              "url" => unique_url(),
              "link" => %{"title" => "Unauthorized"}
            }
          })
        )

      assert %{"errors" => [%{"status" => "403", "code" => "forbidden"}]} =
               json_response(conn, 403)
    end
  end

  defp collect(conn, token, url, title) do
    conn
    |> put_req_header("authorization", "Bearer #{token}")
    |> put_req_header("content-type", "application/vnd.api+json")
    |> put_req_header("accept", "application/vnd.api+json")
    |> post(
      @collect_path,
      Jason.encode!(%{"data" => %{"url" => url, "link" => %{"title" => title}}})
    )
  end

  defp read_all(resource) do
    Ash.read!(resource, domain: Slink.Links, authorize?: false)
  end

  defp links_with_id(link_id) do
    Link
    |> Ash.Query.filter(id == ^link_id)
    |> Ash.read!(domain: Slink.Links, authorize?: false)
  end

  defp user_links_for(link_id) do
    UserLink
    |> Ash.Query.filter(link_id == ^link_id)
    |> Ash.read!(domain: Slink.Links, authorize?: false)
  end

  defp fetch_link(link_id) do
    Link
    |> Ash.Query.filter(id == ^link_id)
    |> Ash.read_one(domain: Slink.Links, authorize?: false)
  end

  defp fetch_user_link(link_id, user_id) do
    UserLink
    |> Ash.Query.filter(link_id == ^link_id and user_id == ^user_id)
    |> Ash.read_one(domain: Slink.Links, authorize?: false)
  end
end
