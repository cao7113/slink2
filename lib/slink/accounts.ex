defmodule Slink.Accounts do
  use Ash.Domain, otp_app: :slink, extensions: [AshAdmin.Domain]

  admin do
    show? true
  end

  resources do
    resource Slink.Accounts.User
    resource Slink.Accounts.UserIdentity
    resource Slink.Accounts.Token
    resource Slink.Accounts.ApiKey
  end

  require Ash.Query
  alias Slink.Accounts.User

  @typedoc "A user struct, a user id or an email address."
  @type user_ref :: User.t() | String.t()

  @doc """
  Resolves `user_ref` to a user.

  Ids are looked up by primary key, anything else is treated as an email.
  Lookups bypass read authorization: policies guard mutations, and this helper
  only resolves existing records for operational callers.
  """
  def fetch_user_by_ref(user_ref, opts \\ [])
  def fetch_user_by_ref(%User{} = user, _opts), do: {:ok, user}

  def fetch_user_by_ref(user_ref, opts) when is_binary(user_ref) do
    opts = Keyword.merge([domain: __MODULE__, authorize?: false], opts)

    case Ecto.UUID.cast(user_ref) do
      {:ok, user_id} ->
        User
        |> Ash.Query.filter(id == ^user_id)
        |> Ash.read_one(opts)

      :error ->
        User
        |> Ash.Query.for_read(:get_by_email, %{email: String.trim(user_ref)})
        |> Ash.read_one(opts)
    end
  end

  def fetch_user_by_ref(_user_ref, _opts), do: {:ok, nil}

  def get_user(user_ref) do
    fetch_user_by_ref(user_ref)
    |> case do
      {:ok, result} -> result
      _err -> nil
    end
  end
end
