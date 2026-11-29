defmodule Slink.Links.TagTest do
  use Slink.DataCase, async: false

  alias Slink.Links.Tag
  alias Slink.LinksFixtures, as: Fixtures

  test "administrators may rename a tag" do
    admin = Fixtures.admin_user_fixture("admin-rename-tag@example.com")
    {:ok, tag} = Tag.find_or_create("original-name")

    assert {:ok, renamed} = rename(tag, "renamed", admin)
    assert to_string(renamed.name) == "renamed"
  end

  test "administrators may change only the casing of a tag" do
    admin = Fixtures.admin_user_fixture("admin-case-tag@example.com")
    {:ok, tag} = Tag.find_or_create("ai")

    assert {:ok, renamed} = rename(tag, "AI", admin)
    assert to_string(renamed.name) == "AI"
    assert to_string(Ash.get!(Tag, tag.id, domain: Slink.Links, authorize?: false).name) == "AI"
  end

  test "renaming to another tag's name is rejected" do
    admin = Fixtures.admin_user_fixture("admin-conflict-tag@example.com")
    {:ok, tag} = Tag.find_or_create("ai")
    {:ok, _other} = Tag.find_or_create("ml")

    assert {:error, %Ash.Error.Invalid{}} = rename(tag, "ML", admin)
  end

  test "non-administrators cannot rename a tag" do
    user = Fixtures.user_fixture("user-rename-tag@example.com")
    {:ok, tag} = Tag.find_or_create("original-name")

    assert {:error, %Ash.Error.Forbidden{}} = rename(tag, "renamed", user)
  end

  test "anonymous actors cannot rename a tag" do
    {:ok, tag} = Tag.find_or_create("original-name")

    assert {:error, %Ash.Error.Forbidden{}} = rename(tag, "renamed", nil)
  end

  defp rename(tag, name, actor) do
    tag
    |> Ash.Changeset.for_update(:update, %{name: name}, actor: actor)
    |> Ash.update(domain: Slink.Links, actor: actor, authorize?: true)
  end
end
