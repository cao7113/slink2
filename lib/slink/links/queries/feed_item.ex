defmodule Slink.Links.Queries.FeedItem do
  @moduledoc """
  One row of `Slink.Links.Queries.Feed.page/3`.

  A row is a `Link` plus the current actor's `UserLink` (which may be absent).
  The personal fields are `nil` when the actor has not collected the link, so
  the shared feed and the personal layer are consumed through one shape.

  The display rules live here only:

      display_title = my_title || link.title
      display_note  = my_note
  """

  alias Slink.Links.Link
  alias Slink.Links.UserLink

  defstruct [
    :id,
    :link,
    :my_user_link_id,
    :my_title,
    :my_note,
    :my_collected_at,
    :timestamp,
    :display_title,
    :display_note,
    collected?: false,
    mine?: false,
    private?: false
  ]

  @type sort :: :updated | :collected | :submitted

  @type t :: %__MODULE__{
          id: Ecto.UUID.t(),
          link: Link.t(),
          my_user_link_id: Ecto.UUID.t() | nil,
          my_title: String.t() | nil,
          my_note: String.t() | nil,
          my_collected_at: DateTime.t() | nil,
          collected?: boolean(),
          mine?: boolean(),
          private?: boolean(),
          timestamp: DateTime.t(),
          display_title: String.t(),
          display_note: String.t() | nil
        }

  @doc """
  Builds an item from a `Link` based read.

  `link.user_links` holds at most the actor's own collection when the feed
  loaded it; an unloaded or empty relationship means "not collected".
  """
  @spec from_link(Link.t(), Slink.Accounts.User.t() | nil, sort()) :: t()
  def from_link(%Link{} = link, actor, sort) do
    user_link =
      case link.user_links do
        %Ash.NotLoaded{} -> nil
        nil -> nil
        user_links -> List.first(user_links)
      end

    build(link, user_link, actor, sort)
  end

  @doc """
  Builds an item from a `UserLink` based read (`scope=collected`).
  """
  @spec from_user_link(UserLink.t(), Slink.Accounts.User.t() | nil, sort()) :: t()
  def from_user_link(%UserLink{} = user_link, actor, sort) do
    build(user_link.link, user_link, actor, sort)
  end

  @doc """
  Recomputes the personal layer after a collect/uncollect.

  Pass `nil` for `user_link` to mark the row as not collected. The shared
  fields (`link`, `mine?`, `private?`) are kept.
  """
  @spec put_user_link(t(), UserLink.t() | nil, sort()) :: t()
  def put_user_link(%__MODULE__{} = item, user_link, sort) do
    my_title = user_link && user_link.title
    my_note = user_link && user_link.personal_note

    %{
      item
      | my_user_link_id: user_link && user_link.id,
        my_title: my_title,
        my_note: my_note,
        my_collected_at: user_link && user_link.collected_at,
        collected?: not is_nil(user_link),
        timestamp: timestamp(item.link, user_link, sort),
        display_title: my_title || item.link.title,
        display_note: my_note
    }
  end

  defp build(link, user_link, actor, sort) do
    %__MODULE__{
      id: link.id,
      link: link,
      mine?: not is_nil(actor) and link.submitter_id == actor.id,
      private?: link.visibility == :private
    }
    |> put_user_link(user_link, sort)
  end

  defp timestamp(link, user_link, :collected) do
    (user_link && user_link.collected_at) || link.updated_at
  end

  defp timestamp(link, _user_link, :submitted), do: link.inserted_at
  defp timestamp(link, _user_link, :updated), do: link.updated_at
end
