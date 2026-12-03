defmodule Mix.Tasks.Slink.ImportLegacy do
  use Mix.Task

  alias Slink.Accounts
  alias Slink.Links
  alias Slink.Ops.LegacyImport
  alias Slink.Repo

  @shortdoc "Dry-run or import links from a legacy Slink JSON export"
  @latest_migration 20_261_202_081_701
  @blocked_source_database "slink_prod_fly_20261203062643"
  @requirements []

  @impl Mix.Task
  def run(args) do
    ensure_dev!()
    options = parse_options!(args)
    configure_database!(options.database)
    Mix.Task.run("app.start")

    with {:ok, data} <- read_export(options.file),
         {:ok, plan} <- LegacyImport.prepare(data) do
      report(options, plan)

      case options.mode do
        :dry_run -> IO.puts("Dry run only. No target data was written.")
        :execute -> import!(options, plan)
      end
    else
      {:error, reason} -> Mix.raise("Legacy import preflight failed: #{inspect(reason)}")
    end
  end

  defp ensure_dev! do
    unless Mix.env() == :dev do
      Mix.raise("mix slink.import_legacy can only run in the dev environment")
    end
  end

  defp parse_options!(args) do
    {options, remaining, invalid} =
      OptionParser.parse(args,
        strict: [
          database: :string,
          file: :string,
          user: :string,
          execute: :boolean
        ]
      )

    database = Keyword.get(options, :database, "slink2_dev")
    file = Keyword.get(options, :file)

    cond do
      remaining != [] ->
        Mix.raise("Unexpected arguments: #{Enum.join(remaining, " ")}")

      invalid != [] ->
        Mix.raise("Invalid options: #{inspect(invalid)}")

      not valid_database_name?(database) ->
        Mix.raise("Invalid database name")

      database == @blocked_source_database ->
        Mix.raise("Refusing to import into the legacy source database")

      is_nil(file) or file == "" ->
        Mix.raise(
          "Usage: mix slink.import_legacy --file PATH [--user EMAIL_OR_UUID] [--database NAME] [--execute]"
        )

      Keyword.get(options, :execute, false) and is_nil(Keyword.get(options, :user)) ->
        Mix.raise("--user is required with --execute")

      true ->
        %{
          database: database,
          file: Path.expand(file),
          user: Keyword.get(options, :user),
          mode: if(Keyword.get(options, :execute, false), do: :execute, else: :dry_run)
        }
    end
  end

  defp valid_database_name?(name), do: Regex.match?(~r/^[a-zA-Z0-9_]+$/, name)

  defp configure_database!(database) do
    config = Application.fetch_env!(:slink, Repo)
    Application.put_env(:slink, Repo, Keyword.put(config, :database, database))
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

  defp report(options, plan) do
    target_database =
      Repo.query!("SELECT current_database()", []).rows
      |> hd()
      |> hd()

    unless target_database == options.database do
      Mix.raise(
        "Refusing to continue: expected #{options.database}, connected to #{target_database}"
      )
    end

    migration =
      Repo.query!("SELECT max(version) FROM schema_migrations", []).rows
      |> hd()
      |> hd()

    unless migration == @latest_migration do
      Mix.raise("Unexpected Slink2 schema version: #{inspect(migration)}")
    end

    existing_keys = existing_url_keys()
    collisions = Enum.count(plan.links, &MapSet.member?(existing_keys, &1.url_key))

    IO.puts("Target database: #{target_database}")
    IO.puts("Export file: #{options.file}")
    IO.puts("Import plan: #{inspect(plan.summary)}")
    IO.puts("Links already present in target: #{collisions}")
    if options.user, do: IO.puts("Target actor was supplied.")
  end

  defp import!(options, plan) do
    actor =
      case Accounts.fetch_user_by_ref(options.user) do
        {:ok, %Slink.Accounts.User{} = user} ->
          if is_nil(user.allow_submit_at) and not Slink.Admins.admin?(user) do
            Mix.raise("The selected user is not eligible to submit links")
          end

          user

        _ ->
          Mix.raise("The selected user does not exist in the target database")
      end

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
      {:ok, count} ->
        IO.puts("Imported #{count} links and their tags into #{options.database}.")

      {:error, reason} ->
        Mix.raise("Import rolled back: #{inspect(reason)}")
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
end
