defmodule Slink.LinksFixtures do
  @moduledoc """
  Test helpers for links, collections, and submission eligibility.
  """

  require Ash.Query

  alias Slink.Links.Link
  alias Slink.Links.UserLink

  def user_fixture(email), do: Slink.AccountsFixtures.user_fixture(email)

  def eligible_user_fixture(email) do
    _user = Slink.AccountsFixtures.user_fixture(email)

    {:ok, user} = Slink.Ops.grant_submit_access(email)
    user
  end

  def admin_user_fixture(email) do
    user = Slink.AccountsFixtures.user_fixture(email)
    {:ok, _admin} = Slink.Admins.bootstrap_admin(user)
    user
  end

  def unique_url do
    "https://example.com/links/#{System.unique_integer([:positive])}"
  end

  def link_fixture(actor, attrs \\ %{}) do
    attrs =
      Map.merge(
        %{
          url: unique_url(),
          title: "Example link"
        },
        attrs
      )

    {:ok, link} =
      Link
      |> Ash.Changeset.for_create(:create, attrs, actor: actor)
      |> Ash.create(domain: Slink.Links, actor: actor, authorize?: true)

    link
  end

  def collect_fixture(user, link) do
    {:ok, user_link} =
      UserLink
      |> Ash.Changeset.for_create(:collect, %{link_id: link.id}, actor: user)
      |> Ash.create(domain: Slink.Links, actor: user, authorize?: true)

    user_link
  end

  def reload_link(link) do
    Ash.get!(Link, link.id, domain: Slink.Links, authorize?: false)
  end

  def reload_link(link, load) do
    Link
    |> Ash.Query.filter(id == ^link.id)
    |> Ash.Query.load(load)
    |> Ash.read_one!(domain: Slink.Links, authorize?: false)
  end
end
