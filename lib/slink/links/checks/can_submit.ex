defmodule Slink.Links.Checks.CanSubmit do
  @moduledoc """
  Authorizes link creation for users with an active submission grant.

  The user is re-read from the database so a revoked `allow_submit_at` takes
  effect immediately rather than lingering in a stale session actor.
  Administrators may always submit.
  """

  use Ash.Policy.SimpleCheck

  alias Slink.Accounts.User

  @impl true
  def describe(_opts), do: "the actor may submit links"

  @impl true
  def match?(%User{id: user_id}, _context, _opts) when is_binary(user_id) do
    case Slink.Accounts.fetch_user_by_ref(user_id) do
      {:ok, %User{allow_submit_at: allow_submit_at}} when not is_nil(allow_submit_at) ->
        true

      {:ok, %User{} = user} ->
        Slink.Admins.admin?(user)

      _other ->
        false
    end
  end

  def match?(_actor, _context, _opts), do: false
end
