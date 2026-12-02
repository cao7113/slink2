defmodule Slink.Links.LinkLocks do
  @moduledoc """
  Row-lock helpers shared by the collect, visibility, and delete flows.

  Updating a user's link state and changing visibility both take the same
  `FOR UPDATE` lock on the link row. That serializes "someone is collecting"
  against "the submitter is making it private", so the reference count used for
  the visibility decision cannot change between the check and the write.
  """

  alias Slink.Repo

  @doc """
  Locks the link row and reports whether `actor_id` may create personal state for it.

  Public links may receive personal state from anyone; private links only from
  their submitter. Missing links are treated the same as private links for
  everyone else, so requests never reveal whether a row exists.
  """
  @spec collectable?(String.t(), String.t() | nil) :: boolean()
  def collectable?(link_id, actor_id) do
    case Repo.query!(
           """
           SELECT visibility = 'public' OR submitter_id = $2
           FROM links
           WHERE id = $1
           FOR UPDATE
           """,
           [Ecto.UUID.dump!(link_id), actor_id && Ecto.UUID.dump!(actor_id)]
         ) do
      %{rows: [[collectable?]]} -> collectable?
      %{rows: []} -> false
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
            """
            SELECT count(*)
            FROM user_links
            WHERE link_id = $1
              AND user_id <> $2
              AND collected_at IS NOT NULL
            """,
            [Ecto.UUID.dump!(link_id), Ecto.UUID.dump!(submitter_id)]
          )

        count > 0
    end
  end
end
