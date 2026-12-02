defmodule Mix.Tasks.Dev.Data do
  use Mix.Task
  # alias Slink.Ops

  @shortdoc "Load dev data"
  @requirements ["app.start"]

  @impl Mix.Task
  def run(_args) do
    unless Mix.env() == :dev do
      Mix.raise("mix dev.data can only be run in the dev environment")
    end

    master = Slink.Admins.master()
    sh = Mix.shell()

    "test/data/links.json"
    |> File.read!()
    |> Jason.decode!()
    |> Enum.each(fn %{"title" => title, "url" => url} ->
      Slink.Links.submit_link(master, url, %{title: title})
      sh.info("Import link #{title} #{url} ")
    end)
  end
end
