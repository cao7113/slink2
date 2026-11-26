defmodule Slink.Links do
  @moduledoc """
  Domain for shared links and personal collections.

  A `Slink.Links.Link` is the single public record for a URL. Authenticated
  users collect public links through `Slink.Links.UserLink`, which also holds
  the collector's private note. Public tags and derived sites live here too.
  """

  use Ash.Domain, otp_app: :slink, extensions: [AshAdmin.Domain, AshJsonApi.Domain]

  admin do
    show? true
  end

  resources do
    resource Slink.Links.Link
    resource Slink.Links.LinkTag
    resource Slink.Links.Site
    resource Slink.Links.Tag
    resource Slink.Links.UserLink
  end
end
