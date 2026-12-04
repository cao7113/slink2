defmodule Slink.Ops.LegacyImportTest do
  use ExUnit.Case, async: true

  alias Slink.Ops.LegacyImport

  test "skips every link in a normalized URL collision group" do
    assert {:ok, plan} = LegacyImport.prepare(export_data())

    assert plan.summary.exported_links == 3
    assert plan.summary.importable_links == 1
    assert plan.summary.skipped_links == 2
    assert plan.summary.normalized_url_collision_groups == 1
    assert plan.summary.tag_names == 1
    assert plan.summary.tag_associations == 1
    assert [%{legacy_id: 3, tag_names: ["keep"]}] = plan.links
  end

  test "parses UTC timestamps as naive UTC values for Slink2" do
    assert {:ok, plan} = LegacyImport.prepare(export_data())

    assert [%{inserted_at: ~N[2025-01-03 04:05:06], updated_at: ~N[2025-01-04 05:06:07]}] =
             plan.links
  end

  test "rejects timestamps with a non-UTC offset" do
    data =
      export_data()
      |> Map.update!("links", fn [first | rest] ->
        [%{first | "inserted_at" => "2025-01-03T12:05:06+08:00"} | rest]
      end)

    assert {:error, {:invalid_export_link, 0, {:invalid_utc_timestamp, "inserted_at"}}} =
             LegacyImport.prepare(data)
  end

  test "requires a file and rejects invalid or blocked database overrides" do
    assert {:error, :missing_file} = LegacyImport.run("  ")

    assert {:error, :invalid_database_name} =
             LegacyImport.run("export.json", database: "bad-name")

    assert {:error, :blocked_source_database} =
             LegacyImport.run("export.json", database: "slink_prod_fly_20261203062643")
  end

  defp export_data do
    %{
      "version" => 1,
      "links" => [
        %{
          "legacy_id" => 1,
          "title" => "Duplicate A",
          "url" => "https://example.com/",
          "inserted_at" => "2025-01-03T04:05:06Z",
          "updated_at" => "2025-01-04T05:06:07Z",
          "tags" => ["skip"]
        },
        %{
          "legacy_id" => 2,
          "title" => "Duplicate B",
          "url" => "https://EXAMPLE.com",
          "inserted_at" => "2025-01-03T04:05:06Z",
          "updated_at" => "2025-01-04T05:06:07Z",
          "tags" => ["skip"]
        },
        %{
          "legacy_id" => 3,
          "title" => "Kept",
          "url" => "https://kept.example/",
          "inserted_at" => "2025-01-03T04:05:06Z",
          "updated_at" => "2025-01-04T05:06:07Z",
          "tags" => ["keep"]
        }
      ]
    }
  end
end
