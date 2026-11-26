defmodule Slink.AccountsFixtures do
  @moduledoc """
  Test helpers for local users backed by an Authx identity.
  """

  alias Slink.Accounts.User

  def user_fixture(email) do
    user_info = %{
      "sub" => "test-#{email}-#{System.unique_integer([:positive])}",
      "email" => email,
      "email_verified" => true
    }

    {:ok, user} =
      User
      |> Ash.Changeset.for_create(
        :register_with_authx,
        %{
          user_info: user_info,
          oauth_tokens: %{"access_token" => "test-token"}
        },
        authorize?: false
      )
      |> Ash.create(domain: Slink.Accounts, authorize?: false)

    user
  end

  @doc """
  Creates a valid API key for `user` and returns `{plaintext_token, api_key}`.
  """
  def api_key_fixture(user) do
    expires_at =
      DateTime.utc_now()
      |> DateTime.add(7, :day)
      |> DateTime.truncate(:microsecond)

    {:ok, api_key} =
      Slink.Accounts.ApiKey
      |> Ash.Changeset.for_create(:create, %{user_id: user.id, expires_at: expires_at})
      |> Ash.create(domain: Slink.Accounts, authorize?: false)

    {Ash.Resource.get_metadata(api_key, :plaintext_api_key), api_key}
  end

  def signed_in_conn(user) do
    Phoenix.ConnTest.build_conn()
    |> Plug.Test.init_test_session(%{})
    |> AshAuthentication.Plug.Helpers.store_in_session(user)
  end
end
