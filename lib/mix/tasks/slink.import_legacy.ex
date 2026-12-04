defmodule Mix.Tasks.Slink.ImportLegacy do
  use Mix.Task

  alias Slink.Ops.LegacyImport

  @shortdoc "Dry-run or import links from a legacy Slink JSON export"
  @requirements []

  @impl Mix.Task
  def run(args) do
    options = parse_options!(args)

    case LegacyImport.run(options.file,
           database: options.database,
           user: options.user,
           mode: options.mode
         ) do
      {:ok, _result} -> :ok
      {:error, reason} -> Mix.raise("Legacy import failed: #{inspect(reason)}")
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

    file = Keyword.get(options, :file)
    user = Keyword.get(options, :user)

    cond do
      remaining != [] ->
        Mix.raise("Unexpected arguments: #{Enum.join(remaining, " ")}")

      invalid != [] ->
        Mix.raise("Invalid options: #{inspect(invalid)}")

      is_nil(file) or String.trim(file) == "" ->
        Mix.raise(
          "Usage: mix slink.import_legacy --file PATH [--user EMAIL_OR_UUID] [--database NAME] [--execute]"
        )

      not is_nil(user) and String.trim(user) == "" ->
        Mix.raise("--user must not be empty")

      true ->
        %{
          database: Keyword.get(options, :database),
          file: Path.expand(file),
          user: user,
          mode: if(Keyword.get(options, :execute, false), do: :execute, else: :dry_run)
        }
    end
  end
end
