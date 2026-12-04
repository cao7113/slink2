defmodule Slink.Ops.LegacyImport do
  @moduledoc """
  Prepares and imports a Slink legacy JSON export.

  This module is shared by the Mix task and the release command.
  """

  alias Slink.Accounts
  alias Slink.Admins
  alias Slink.Links
  alias Slink.Repo
  alias Slink.Links.Url

  @max_title_length 300
  @max_tag_length 50
  @latest_migration 20_261_202_081_701
  @blocked_source_database "slink_prod_fly_20261203062643"

  def run(file, opts \\ [])

  def run(file, opts) when is_binary(file) and is_list(opts) do
    database = Keyword.get(opts, :database)
    mode = Keyword.get(opts, :mode, :dry_run)

    with :ok <- validate_options(file, database, mode),
         :ok <- configure_database(database),
         {:ok, _started_apps} <- Application.ensure_all_started(:slink),
         {:ok, data} <- read_export(Path.expand(file)),
         {:ok, plan} <- prepare(data),
         {:ok, target_database} <- verify_target_database(database),
         :ok <- verify_schema() do
      report(file, target_database, Keyword.get(opts, :user), plan)

      case mode do
        :dry_run ->
          IO.puts("Dry run only. No target data was written.")
          {:ok, plan.summary}

        :execute ->
          with {:ok, actor} <- resolve_actor(Keyword.get(opts, :user)),
               {:ok, count} <- import_for_actor(actor, plan) do
            IO.puts("Imported #{count} links and their tags into #{target_database}.")
            {:ok, count}
          end
      end
    end
  end

  def run(_file, _opts), do: {:error, :invalid_options}

  defp validate_options(file, database, mode) do
    cond do
      String.trim(file) == "" ->
        {:error, :missing_file}

      not is_nil(database) and not valid_database_name?(database) ->
        {:error, :invalid_database_name}

      database == @blocked_source_database ->
        {:error, :blocked_source_database}

      mode not in [:dry_run, :execute] ->
        {:error, :invalid_mode}

      true ->
        :ok
    end
  end

  defp valid_database_name?(name) when is_binary(name),
    do: Regex.match?(~r/^[a-zA-Z0-9_]+$/, name)

  defp valid_database_name?(_name), do: false

  defp configure_database(nil), do: :ok

  defp configure_database(database) do
    config = Application.fetch_env!(:slink, Repo)
    Application.put_env(:slink, Repo, Keyword.put(config, :database, database))
    :ok
  end

  defp read_export(file) do
    with {:ok, contents} <- File.read(file),
         {:ok, data} <- Jason.decode(contents) do
      {:ok, data}
    else
      {:error, %File.Error{reason: reason}} -> {:error, {:file_read_failed, reason}}
      {:error, %Jason.DecodeError{}} -> {:error, :invalid_json}
      {:error, reason} -> {:error, reason}
    end
  end

  defp verify_target_database(expected_database) do
    target_database =
      Repo.query!("SELECT current_database()", []).rows
      |> hd()
      |> hd()

    cond do
      target_database == @blocked_source_database ->
        {:error, :blocked_source_database}

      not is_nil(expected_database) and target_database != expected_database ->
        {:error, {:unexpected_database, expected_database, target_database}}

      true ->
        {:ok, target_database}
    end
  end

  defp verify_schema do
    migration =
      Repo.query!("SELECT max(version) FROM schema_migrations", []).rows
      |> hd()
      |> hd()

    if migration == @latest_migration do
      :ok
    else
      {:error, {:unexpected_schema_version, migration}}
    end
  end

  defp report(file, target_database, user, plan) do
    existing_keys = existing_url_keys()
    collisions = Enum.count(plan.links, &MapSet.member?(existing_keys, &1.url_key))

    IO.puts("Target database: #{target_database}")
    IO.puts("Export file: #{Path.expand(file)}")
    IO.puts("Import plan: #{inspect(plan.summary)}")
    IO.puts("Links already present in target: #{collisions}")
    IO.puts(if user, do: "Target actor was supplied.", else: "Target actor: master user.")
  end

  defp resolve_actor(nil) do
    case Admins.master() do
      %Slink.Accounts.User{} = user -> {:ok, user}
      nil -> {:error, :master_user_not_found}
    end
  end

  defp resolve_actor(user_ref) do
    case Accounts.fetch_user_by_ref(user_ref) do
      {:ok, %Slink.Accounts.User{} = user} -> {:ok, user}
      _ -> {:error, :user_not_found}
    end
  end

  defp import_for_actor(actor, plan) do
    if is_nil(actor.allow_submit_at) and not Admins.admin?(actor) do
      {:error, :user_not_eligible_to_submit}
    else
      import_links(actor, plan)
    end
  end

  defp import_links(actor, plan) do
    case Repo.transaction(
           fn ->
             assert_no_target_url_conflicts!(plan)

             Enum.each(plan.links, fn item ->
               case Links.submit_link(actor, item.url, %{
                      title: item.title,
                      tag_names: item.tag_names
                    }) do
                 {:ok, link} -> restore_link_timestamps!(link.id, item)
                 {:error, _error} -> Repo.rollback({:link_import_failed, item.legacy_id})
               end
             end)

             length(plan.links)
           end,
           timeout: :infinity
         ) do
      {:ok, count} -> {:ok, count}
      {:error, reason} -> {:error, {:import_rolled_back, reason}}
    end
  end

  defp assert_no_target_url_conflicts!(plan) do
    existing = existing_url_keys()

    case Enum.find(plan.links, &MapSet.member?(existing, &1.url_key)) do
      nil -> :ok
      _item -> Repo.rollback(:target_contains_matching_url)
    end
  end

  defp existing_url_keys do
    Repo.query!("SELECT url_key FROM links", []).rows
    |> List.flatten()
    |> MapSet.new()
  end

  defp restore_link_timestamps!(link_id, item) do
    result =
      Repo.query!(
        "UPDATE links SET inserted_at = $1::timestamp, updated_at = $2::timestamp WHERE id = $3::uuid",
        [item.inserted_at, item.updated_at, Ecto.UUID.dump!(link_id)]
      )

    if result.num_rows != 1 do
      Repo.rollback({:timestamp_restore_failed, item.legacy_id})
    end
  end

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
