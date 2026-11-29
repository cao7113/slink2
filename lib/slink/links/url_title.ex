defmodule Slink.Links.UrlTitle do
  @moduledoc """
  Derives a human-readable title from a URL.

  Used when a link is created without a title: the URL path is split into
  segments, decoded, stripped of common file extensions, and joined with
  spaces. The host (via `Slink.Links.UrlNormalizer`) is used when the path has
  no usable segments, and the raw URL when the input cannot be normalized.

  The result is never `nil` or empty, and is truncated to 300 characters so it
  fits the `links.title` constraint.
  """

  alias Slink.Links.UrlNormalizer

  @max_length 300
  @extensions ~w(.html .htm .php .asp .aspx .jsp)
  @default_names ~w(index default home)

  @doc """
  Returns a title derived from `url`.
  """
  @spec derive(String.t()) :: String.t()
  def derive(url) do
    title =
      case UrlNormalizer.normalize(url) do
        {:ok, %{url: stored_url, host: host}} ->
          path_title(stored_url) || present(host) || present(url)

        {:error, _reason} ->
          present(url)
      end

    (title || "Untitled")
    |> String.slice(0, @max_length)
  end

  defp path_title(url) do
    segments =
      url
      |> URI.parse()
      |> path_segments()
      |> Enum.map(&humanize_segment/1)
      |> Enum.reject(&(&1 == ""))
      |> drop_trailing_default_names()

    case segments do
      [] -> nil
      segments -> segments |> Enum.join(" ") |> capitalize_first()
    end
  end

  defp path_segments(%URI{path: path}) when is_binary(path) and path != "" do
    path
    |> String.split("/")
    |> Enum.reject(&(&1 == ""))
  end

  defp path_segments(_uri), do: []

  defp humanize_segment(segment) do
    segment
    |> URI.decode()
    |> strip_extension()
    |> String.replace(~r/[-_+]+/, " ")
    |> String.replace(~r/\s+/, " ")
    |> String.trim()
  end

  defp strip_extension(segment) do
    extension = Path.extname(segment)

    if String.downcase(extension) in @extensions do
      String.slice(segment, 0, String.length(segment) - String.length(extension))
    else
      segment
    end
  end

  defp drop_trailing_default_names(segments) do
    segments
    |> Enum.reverse()
    |> Enum.drop_while(&(String.downcase(&1) in @default_names))
    |> Enum.reverse()
  end

  defp capitalize_first(value) do
    case String.next_grapheme(value) do
      nil -> ""
      {first, rest} -> String.upcase(first) <> rest
    end
  end

  defp present(value) when is_binary(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end

  defp present(_value), do: nil
end
