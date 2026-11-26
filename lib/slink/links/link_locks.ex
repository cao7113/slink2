defmodule Slink.Links.LinkLocks do
  @moduledoc """
  Row-lock helpers shared by the collect, visibility, and delete flows.

  Collecting a link and changing its visibility both take the same
  `FOR UPDATE` lock on the link row. That serializes "someone is collecting"
  against "the submitter is making it private", so the reference count used for
  the visibility decision cannot change between the check and the write.
  """

  alias Slink.Repo

  @doc """
  Locks the link row and returns its visibility, or `nil` when it no longer
  exists.
  """
  @spec locked_visibility(String.t()) :: String.t() | nil
  def locked_visibility(link_id) do
    case Repo.query!(
           "SELECT visibility FROM links WHERE id = $1 FOR UPDATE",
           [Ecto.UUID.dump!(link_id)]
         ) do
      %{rows: [[visibility]]} -> visibility
      %{rows: []} -> nil
    end
  end

  @doc """
  Locks the link row and returns whether anyone other than `submitter_id`
  collected it.
  """
  @spec other_collectors?(String.t(), String.t()) :: boolean()
  def other_collectors?(link_id, submitter_id) do
    case Repo.query!(
           "SELECT visibility FROM links WHERE id = $1 FOR UPDATE",
           [Ecto.UUID.dump!(link_id)]
         ) do
      %{rows: []} ->
        false

      %{rows: [_visibility]} ->
        %{rows: [[count]]} =
          Repo.query!(
            "SELECT count(*) FROM user_links WHERE link_id = $1 AND user_id <> $2",
            [Ecto.UUID.dump!(link_id), Ecto.UUID.dump!(submitter_id)]
          )

        count > 0
    end
  end
end
