defmodule Slink.Links.Queries.Sites do
  @moduledoc """
  Read-only site summaries for the home sidebar.
  """

  alias Slink.Links.Queries.Sidebar

  @type site_summary :: Sidebar.site_summary()

  @spec list(Slink.Accounts.User.t() | nil) ::
          {:ok, %{hot: [site_summary()], latest: [site_summary()]}} | {:error, term()}
  def list(actor) do
    case Sidebar.list(actor) do
      {:ok, %{sites: summaries}} -> {:ok, summaries}
      {:error, error} -> {:error, error}
    end
  end
end
