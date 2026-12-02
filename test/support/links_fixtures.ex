defmodule Slink.LinksFixtures do
  @moduledoc """
  Test helpers for links, collections, and submission eligibility.
  """

  require Ash.Query

  alias Slink.Links.Link
  alias Slink.Links.UserLink

  def user_fixture(email), do: Slink.AccountsFixtures.user_fixture(email)

  def eligible_user_fixture(email) do
    # Return the freshly registered user: its auth metadata still carries the
    # session token, while `CanSubmit` re-reads `allow_submit_at` from the DB.
    user = Slink.AccountsFixtures.user_fixture(email)
    {:ok, _granted} = Slink.Ops.grant_submit_access(email)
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
      |> Ash.Changeset.for_create(:submit, attrs, actor: actor)
      |> Ash.create(domain: Slink.Links, actor: actor, authorize?: true)

    link
  end

  def tagged_link_fixture(actor, tag_names, attrs \\ %{}) do
    link = link_fixture(actor, attrs)
    {:ok, link} = Slink.Links.update_link(actor, link, %{tag_names: tag_names})
    link
  end

  def link_on_host_fixture(actor, host, attrs \\ %{}) do
    url = "https://#{host}/links/#{System.unique_integer([:positive])}"
    link_fixture(actor, Map.put(attrs, :url, url))
  end

  def collect_fixture(user, link, attrs \\ %{}) do
    {collected_at, attrs} =
      attrs
      |> Map.take([:title, :personal_note, :collected_at])
      |> Map.pop(:collected_at)

    {:ok, user_link} =
      UserLink
      |> Ash.Changeset.for_create(:collect, Map.put(attrs, :link_id, link.id), actor: user)
      |> Ash.create(domain: Slink.Links, actor: user, authorize?: true)

    # `collected_at` is not an accepted collect attribute (imports set it in a
    # follow-up step), so tests that need a deterministic order force it here.
    if collected_at do
      user_link
      |> Ash.Changeset.for_update(:update_user_link, %{}, actor: user)
      |> Ash.Changeset.force_change_attribute(:collected_at, collected_at)
      |> Ash.update!(domain: Slink.Links, actor: user)
    else
      user_link
    end
  end

  def pin_fixture(user, link, attrs \\ %{}) do
    pinned_at = Map.get(attrs, :pinned_at)

    changeset =
      UserLink
      |> Ash.Changeset.for_create(:pin, %{link_id: link.id}, actor: user)
      |> then(fn changeset ->
        if pinned_at do
          Ash.Changeset.force_change_attribute(changeset, :pinned_at, pinned_at)
        else
          changeset
        end
      end)

    {:ok, user_link} = Ash.create(changeset, domain: Slink.Links, actor: user, authorize?: true)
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
