defmodule Slink.Repo.Migrations.AddFeedIndexes do
  @moduledoc """
  Indexes for the merged home feed (`Slink.Links.feed_page/3`).

  The feed reads either `links` (scopes `all`/`uncollected`/`mine`) or
  `user_links` (scope `collected`), always newest-first with `id` as the
  pagination tiebreaker. See docs/home.md section 9.3.
  """

  use Ecto.Migration

  def up do
    create index(:links, [:visibility, "updated_at DESC", "id DESC"],
             name: "links_feed_updated_index"
           )

    create index(:links, [:submitter_id, "updated_at DESC", "id DESC"],
             name: "links_feed_submitter_index"
           )

    create index(:user_links, [:user_id, "collected_at DESC", "id DESC"],
             name: "user_links_feed_collected_index"
           )
  end

  def down do
    drop index(:links, name: "links_feed_updated_index")
    drop index(:links, name: "links_feed_submitter_index")
    drop index(:user_links, name: "user_links_feed_collected_index")
  end
end
