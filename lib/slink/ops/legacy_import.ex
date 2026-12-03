defmodule Slink.Ops.LegacyImport do
  @moduledoc false

  alias Slink.Links.Url

  @max_title_length 300
  @max_tag_length 50

  def prepare(%{"version" => 1, "links" => links}) when is_list(links) do
    with {:ok, prepared} <- prepare_links(links),
         :ok <- ensure_unique_legacy_ids(prepared) do
      collisions =
        prepared
        |> Enum.group_by(& &1.url_key)
        |> Enum.filter(fn {_key, rows} -> length(rows) > 1 end)

      skipped_ids =
        collisions
        |> Enum.flat_map(fn {_key, rows} -> Enum.map(rows, & &1.legacy_id) end)
        |> MapSet.new()

      kept = Enum.reject(prepared, &MapSet.member?(skipped_ids, &1.legacy_id))
      tag_names = kept |> Enum.flat_map(& &1.tag_names) |> Enum.uniq_by(&String.downcase/1)

      {:ok,
       %{
         links: kept,
         summary: %{
           exported_links: length(prepared),
           importable_links: length(kept),
           skipped_links: MapSet.size(skipped_ids),
           normalized_url_collision_groups: length(collisions),
           tag_names: length(tag_names),
           tag_associations: Enum.reduce(kept, 0, &(length(&1.tag_names) + &2))
         }
       }}
    end
  end

  def prepare(_data), do: {:error, :invalid_export_format}

  defp prepare_links(links) do
    links
    |> Enum.with_index()
    |> Enum.reduce_while({:ok, []}, fn {link, index}, {:ok, prepared} ->
      case prepare_link(link) do
        {:ok, row} ->
          {:cont, {:ok, [row | prepared]}}

        {:error, reason} ->
          {:halt, {:error, {:invalid_export_link, index, reason}}}
      end
    end)
    |> case do
      {:ok, prepared} -> {:ok, Enum.reverse(prepared)}
      error -> error
    end
  end

  defp prepare_link(link) when is_map(link) do
    with {:ok, legacy_id} <- required(link, "legacy_id"),
         {:ok, title} <- required_string(link, "title"),
         :ok <- validate_title(title),
         {:ok, raw_url} <- required_string(link, "url"),
         {:ok, parsed_url} <- parse_url(raw_url),
         {:ok, inserted_at} <- parse_timestamp(link, "inserted_at"),
         {:ok, updated_at} <- parse_timestamp(link, "updated_at"),
         {:ok, tags} <- prepare_tags(Map.get(link, "tags")) do
      {:ok,
       %{
         legacy_id: legacy_id,
         title: title,
         url: parsed_url.raw,
         url_key: parsed_url.key,
         inserted_at: inserted_at,
         updated_at: updated_at,
         tag_names: tags
       }}
    end
  end

  defp prepare_link(_link), do: {:error, :not_an_object}

  defp required(map, key) do
    case Map.fetch(map, key) do
      {:ok, value} when is_binary(value) or is_integer(value) -> {:ok, value}
      _ -> {:error, {:missing_or_invalid, key}}
    end
  end

  defp required_string(map, key) do
    case Map.fetch(map, key) do
      {:ok, value} when is_binary(value) and value != "" -> {:ok, value}
      _ -> {:error, {:missing_or_invalid, key}}
    end
  end

  defp validate_title(title) do
    if String.trim(title) != "" and String.length(title) <= @max_title_length do
      :ok
    else
      {:error, :invalid_title}
    end
  end

  defp parse_url(raw_url) do
    case Url.parse(raw_url) do
      {:ok, parsed} -> {:ok, parsed}
      {:error, reason} -> {:error, {:invalid_url, reason}}
    end
  end

  defp parse_timestamp(map, key) do
    with {:ok, value} <- required_string(map, key),
         {:ok, datetime, 0} <- DateTime.from_iso8601(value) do
      {:ok, DateTime.to_naive(datetime)}
    else
      _ -> {:error, {:invalid_utc_timestamp, key}}
    end
  end

  defp prepare_tags(tags) when is_list(tags) do
    if Enum.all?(tags, fn tag ->
         is_binary(tag) and String.trim(tag) != "" and String.length(tag) <= @max_tag_length
       end) do
      {:ok, Enum.uniq_by(tags, &String.downcase(String.trim(&1)))}
    else
      {:error, :invalid_tags}
    end
  end

  defp prepare_tags(_tags), do: {:error, :invalid_tags}

  defp ensure_unique_legacy_ids(links) do
    ids = Enum.map(links, & &1.legacy_id)
    if length(ids) == length(Enum.uniq(ids)), do: :ok, else: {:error, :duplicate_legacy_id}
  end
end
