defmodule Slink.Links.Queries.Tags do
  @moduledoc """
  Compatibility entry point for tag summaries in the home sidebar.
  """

  alias Slink.Links.Queries.Sidebar

  @type tag_summary :: Sidebar.tag_summary()

  @spec list(Slink.Accounts.User.t() | nil) ::
          {:ok, %{hot: [tag_summary()], latest: [tag_summary()]}} | {:error, term()}
  def list(actor) do
    case Sidebar.list(actor) do
      {:ok, %{tags: summaries}} -> {:ok, summaries}
      {:error, error} -> {:error, error}
    end
  end
end
