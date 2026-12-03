defmodule Slink.Links.Commands.CollectUrl do
  @moduledoc """
  Collects a URL for a user: resolves the `Link` for that URL, then writes the
  collector's `UserLink`.

  The URL half - normalization, visibility, submission eligibility and the
  insert race - belongs to `Slink.Links.ensure_link_by_url/3`; this module adds
  the personal half and the `action` result on top of it. Cross-resource
  orchestration and the transaction boundary live here. Link and UserLink
  invariants (submission eligibility, collectability, ownership) stay in their
  resource actions, and authorization is still enforced by resource policies.
  """

  alias Slink.Links

  @opts [:link_params, :user_link_params]

  @type user_link_info :: %{
          id: Ecto.UUID.t(),
          title: String.t() | nil,
          personal_note: String.t() | nil,
          collected_at: DateTime.t()
        }

  @type action :: :created | :collected | :already_collected

  @type result :: %{
          link_id: Ecto.UUID.t(),
          url: String.t(),
          title: String.t(),
          action: action(),
          user_link: user_link_info()
        }

  @doc """
  Collects `url` for `actor`.

  ## Options

    * `:link_params` - map of shared link attributes applied only when the link
      is created: `:title`, `:desc`, `:tag_names`
    * `:user_link_params` - map of personal attributes for the collector's
      `UserLink`: `:title`, `:personal_note`

  Returns the link summary plus the collector's `UserLink`. When the user has
  already collected the link, its collection timestamp is refreshed without
  overwriting its private title or note, and `action` is `:already_collected`.
  """
  @spec run(Slink.Accounts.User.t(), String.t(), keyword()) ::
          {:ok, result()} | {:error, term()}
  def run(actor, url, opts \\ [])

  def run(%{id: actor_id} = actor, url, opts) when is_binary(actor_id) do
    opts = validate_opts!(opts)

    Slink.Repo.transaction(fn ->
      case collect(actor, url, opts) do
        {:ok, result} -> result
        {:error, error} -> Slink.Repo.rollback(error)
      end
    end)
  end

  def run(_actor, _url, _opts) do
    {:error, Ash.Error.Forbidden.exception([])}
  end

  defp collect(actor, url, opts) do
    with {:ok, link, status} <- Links.ensure_link_by_url(actor, url, link_attrs(opts)) do
      collect_user_link(actor, link, status == :created, opts)
    end
  end

  defp collect_user_link(actor, link, created?, opts) do
    case existing_user_link(actor, link, created?) do
      {:ok, nil} ->
        action = if created?, do: :created, else: :collected

        with {:ok, user_link} <- Links.collect_link(actor, link.id, user_link_opts(opts)) do
          {:ok, result(link, user_link, action)}
        end

      {:ok, %Slink.Links.UserLink{collected_at: %DateTime{}}} ->
        with {:ok, refreshed_user_link} <-
               Links.collect_link(actor, link.id, user_link_opts(opts)) do
          {:ok, result(link, refreshed_user_link, :already_collected)}
        end

      {:ok, _personal_link} ->
        with {:ok, user_link} <- Links.collect_link(actor, link.id, user_link_opts(opts)) do
          {:ok, result(link, user_link, :collected)}
        end

      {:error, error} ->
        {:error, error}
    end
  end

  # A link created by this call cannot have been collected already, so the
  # status query is skipped for that branch.
  defp existing_user_link(_actor, _link, true), do: {:ok, nil}
  defp existing_user_link(actor, link, false), do: Links.get_user_link(actor, link.id)

  defp result(link, user_link, action) do
    %{
      link_id: link.id,
      url: link.url,
      title: link.title,
      action: action,
      user_link: %{
        id: user_link.id,
        title: user_link.title,
        personal_note: user_link.personal_note,
        collected_at: user_link.collected_at
      }
    }
  end

  # Shared attributes apply only when the link is created; the URL itself is
  # passed separately to `Links.ensure_link_by_url/3`.
  defp link_attrs(opts) do
    (opts[:link_params] || %{})
    |> Map.take([:title, :desc, :tag_names])
  end

  defp user_link_opts(opts) do
    (opts[:user_link_params] || %{})
    |> Map.take([:title, :personal_note])
    |> Map.to_list()
  end

  defp validate_opts!(opts) do
    unless Keyword.keyword?(opts) do
      raise ArgumentError, "expected a keyword list of options, got: #{inspect(opts)}"
    end

    case Keyword.keys(opts) -- @opts do
      [] -> opts
      unknown -> raise ArgumentError, "unknown collect options: #{inspect(unknown)}"
    end
  end
end
