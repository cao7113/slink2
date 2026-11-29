defmodule Slink.Links.SubmissionEligibilityTest do
  use Slink.DataCase, async: false

  alias Slink.Accounts.User
  alias Slink.Links.Link
  alias Slink.LinksFixtures, as: Fixtures

  test "Ops grants and revokes submission access" do
    user = Fixtures.user_fixture("eligibility@example.com")
    assert is_nil(user.allow_submit_at)

    assert {:ok, %User{allow_submit_at: %DateTime{}}} =
             Slink.Ops.grant_submit_access("ELIGIBILITY@example.com")

    assert {:ok, %User{allow_submit_at: nil}} =
             Slink.Ops.revoke_submit_access("eligibility@example.com")

    assert {:error, :user_not_found} =
             Slink.Ops.grant_submit_access("missing@example.com")

    events =
      Slink.Audit.Event
      |> Ash.read!(domain: Slink.Audit, authorize?: false)
      |> Enum.filter(&(&1.subject_type == "user" and &1.subject_id == user.id))

    assert Enum.map(events, & &1.event_type) |> Enum.sort() ==
             [
               "user.submit_eligibility_granted",
               "user.submit_eligibility_revoked"
             ]

    assert Enum.all?(events, &(&1.details["method"] == "ops"))
  end

  test "revoking access immediately blocks new link creations" do
    user = Fixtures.eligible_user_fixture("revoked@example.com")
    Fixtures.link_fixture(user)

    assert {:ok, %User{allow_submit_at: nil}} =
             Slink.Ops.revoke_submit_access("revoked@example.com")

    assert {:error, %Ash.Error.Forbidden{}} =
             Link
             |> Ash.Changeset.for_create(
               :submit,
               %{url: Fixtures.unique_url(), title: "After revoke"},
               actor: user
             )
             |> Ash.create(domain: Slink.Links, actor: user, authorize?: true)
  end

  test "only administrators may change submission eligibility through the resource" do
    user = Fixtures.user_fixture("member-eligibility@example.com")
    admin = Fixtures.admin_user_fixture("admin-eligibility@example.com")

    assert {:error, %Ash.Error.Forbidden{}} =
             user
             |> Ash.Changeset.for_update(:grant_submit_access, %{}, actor: user)
             |> Ash.update(domain: Slink.Accounts, actor: user, authorize?: true)

    assert {:ok, %User{allow_submit_at: %DateTime{}} = updated} =
             user
             |> Ash.Changeset.for_update(:grant_submit_access, %{}, actor: admin)
             |> Ash.update(domain: Slink.Accounts, actor: admin, authorize?: true)

    assert updated.id == user.id
  end

  test "granting stamps the current time and is idempotent" do
    user = Fixtures.user_fixture("granted-at@example.com")
    admin = Fixtures.admin_user_fixture("admin-granted-at@example.com")

    before = DateTime.utc_now()

    assert {:ok, %User{allow_submit_at: %DateTime{} = granted_at} = granted} =
             grant(user, admin)

    assert DateTime.compare(granted_at, before) in [:gt, :eq]

    # Re-granting keeps the original grant time.
    assert {:ok, %User{allow_submit_at: ^granted_at}} = grant(granted, admin)
  end

  test "revoking clears the grant" do
    admin = Fixtures.admin_user_fixture("admin-revoke-resource@example.com")
    user = Fixtures.eligible_user_fixture("revoke-resource@example.com")

    assert {:ok, %User{allow_submit_at: nil}} =
             user
             |> Ash.Changeset.for_update(:revoke_submit_access, %{}, actor: admin)
             |> Ash.update(domain: Slink.Accounts, actor: admin, authorize?: true)
  end

  defp grant(user, admin) do
    user
    |> Ash.Changeset.for_update(:grant_submit_access, %{}, actor: admin)
    |> Ash.update(domain: Slink.Accounts, actor: admin, authorize?: true)
  end
end
