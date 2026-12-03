defmodule Slink.Links.Queries.Sidebar do
  @moduledoc """
  Read-only tag and site summaries for the home sidebar.

  Both summaries are derived from the same authorized link batches, avoiding
  a second full scan of the visible links.
  """

  alias Slink.Links.Link

  @tag_limit 20
  @site_limit 15
  @batch_size 500

  @type tag_summary :: %{
          id: Ecto.UUID.t(),
          name: String.t(),
          link_count: non_neg_integer(),
          latest_at: DateTime.t()
        }

  @type site_summary :: %{
          id: Ecto.UUID.t(),
          host: String.t(),
          link_count: non_neg_integer(),
          latest_at: DateTime.t()
        }

  @type summaries :: %{
          tags: %{hot: [tag_summary()], latest: [tag_summary()]},
          sites: %{hot: [site_summary()], latest: [site_summary()]}
        }

  @doc """
  Returns top tag and site summaries across all links readable by `actor`.

  Results do not depend on feed scope or filters. Guests count public links;
  signed-in users also count their own private links.
  """
  @spec list(Slink.Accounts.User.t() | nil) ::
          {:ok, summaries()} | {:error, term()}
  def list(actor) do
    query =
      Link
      |> Ash.Query.for_read(:read_feed, %{scope: :all}, actor: actor)
      |> Ash.Query.select([:id, :inserted_at])
      |> Ash.Query.load([:site, link_tags: :tag])
      |> Ash.Query.sort(id: :asc)

    case read_summaries(query, actor, 0, %{tags: %{}, sites: %{}}) do
      {:ok, summaries} -> {:ok, sort_summaries(summaries)}
      {:error, error} -> {:error, error}
    end
  end

  defp read_summaries(query, actor, page, summaries) do
    page_query =
      query
      |> Ash.Query.limit(@batch_size + 1)
      |> Ash.Query.offset(page * @batch_size)

    case Ash.read(page_query, domain: Slink.Links, actor: actor) do
      {:ok, links} ->
        {batch, remaining} = Enum.split(links, @batch_size)
        summaries = aggregate_links(batch, summaries)

        if remaining != [] do
          read_summaries(query, actor, page + 1, summaries)
        else
          {:ok, summaries}
        end

      {:error, error} ->
        {:error, error}
    end
  end

  defp aggregate_links(links, summaries) do
    Enum.reduce(links, summaries, fn link, summaries ->
      summaries
      |> aggregate_site(link)
      |> aggregate_tags(link)
    end)
  end

  defp aggregate_site(summaries, %{site: nil}), do: summaries

  defp aggregate_site(summaries, %{site: site, inserted_at: inserted_at}) do
    Map.update(
      summaries,
      :sites,
      %{site.id => new_site_summary(site, inserted_at)},
      fn sites ->
        Map.update(
          sites,
          site.id,
          new_site_summary(site, inserted_at),
          &increment_summary(&1, inserted_at)
        )
      end
    )
  end

  defp aggregate_tags(summaries, link) do
    Enum.reduce(link.link_tags, summaries, fn link_tag, summaries ->
      tag = link_tag.tag
      name = to_string(tag.name)

      Map.update(
        summaries,
        :tags,
        %{tag.id => new_tag_summary(tag, name, link_tag.inserted_at)},
        fn tags ->
          Map.update(
            tags,
            tag.id,
            new_tag_summary(tag, name, link_tag.inserted_at),
            &increment_summary(&1, link_tag.inserted_at)
          )
        end
      )
    end)
  end

  defp new_site_summary(site, inserted_at) do
    %{id: site.id, host: site.host, link_count: 1, latest_at: inserted_at}
  end

  defp new_tag_summary(tag, name, inserted_at) do
    %{id: tag.id, name: name, link_count: 1, latest_at: inserted_at}
  end

  defp increment_summary(summary, timestamp) do
    %{
      summary
      | link_count: summary.link_count + 1,
        latest_at: latest_timestamp(summary.latest_at, timestamp)
    }
  end

  defp sort_summaries(summaries) do
    %{
      tags: sort_entities(Map.values(summaries.tags), &tag_sort_name/1, @tag_limit),
      sites: sort_entities(Map.values(summaries.sites), &site_sort_name/1, @site_limit)
    }
  end

  defp sort_entities(summaries, name_sorter, limit) do
    %{
      hot:
        summaries
        |> Enum.sort_by(&{-&1.link_count, name_sorter.(&1)})
        |> Enum.take(limit),
      latest:
        summaries
        |> Enum.sort(&latest_before?(&1, &2, name_sorter))
        |> Enum.take(limit)
    }
  end

  defp latest_timestamp(first, second) do
    if DateTime.compare(first, second) == :lt, do: second, else: first
  end

  defp latest_before?(left, right, name_sorter) do
    case DateTime.compare(left.latest_at, right.latest_at) do
      :gt -> true
      :lt -> false
      :eq -> name_sorter.(left) < name_sorter.(right)
    end
  end

  defp tag_sort_name(%{name: name}), do: {String.downcase(name), name}
  defp site_sort_name(%{host: host}), do: {String.downcase(host), host}
end
