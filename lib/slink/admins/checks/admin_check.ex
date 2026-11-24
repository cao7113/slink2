defmodule Slink.Admins.Checks.AdminCheck do
  @moduledoc """
  Authorizes the actor when it is a current administrator.

  Used by the `Slink.Admins.Admin` policies and by `Slink.Audit.Event`. The
  lookup runs against the database, so a stale actor never carries access that
  was withdrawn.
  """

  use Ash.Policy.SimpleCheck

  @impl true
  def describe(_opts), do: "the actor is a current administrator"

  @impl true
  def match?(%Slink.Accounts.User{} = actor, _context, _opts), do: Slink.Admins.admin?(actor)

  def match?(_, _, _), do: false
end
