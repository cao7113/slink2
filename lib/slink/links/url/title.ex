defmodule Slink.Links.Url.Title do
  @moduledoc """
  Derives a human-readable title from a URL string.

  Independent of `Slink.Links.Url` and of URL identity rules: this module only
  looks at a plain string to suggest a display title. Normalization (tracking
  parameters, URL uniqueness) is not its concern, so it never decides whether
  two URLs are the same link.

  The URL path is split into segments, decoded, stripped of common file
  extensions, and joined with spaces. The host is used when the path has no
  usable segments, and the input string when it cannot be parsed.

  The result is never `nil` or empty, and is truncated to 300 characters so it
  fits the `links.title` constraint.
  """

  @max_length 300
  @extensions ~w(.html .htm .php .asp .aspx .jsp)
  @default_names ~w(index default home)

  @doc """
  Returns a title derived from `url`.
  """
  @spec derive(String.t()) :: String.t()
  def derive(url) when is_binary(url) do
    title =
      if http_url?(url) do
        path_title(url) || display_host(url) || present(url)
      else
        present(url)
      end

    (title || "Untitled")
    |> String.slice(0, @max_length)
  end

  defp http_url?(url) do
    case URI.parse(url) do
      %URI{scheme: scheme} when is_binary(scheme) ->
        String.downcase(scheme) in ["http", "https"]

      _uri ->
        false
    end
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

  # Display-only host: lowercased, `www.` dropped for real domains, and a
  # non-default port kept. These rules are intentionally local - identity
  # normalization lives in `Slink.Links.Url.Normalizer`.
  defp display_host(url) do
    case URI.parse(url) do
      %URI{scheme: scheme, host: host} = uri
      when is_binary(scheme) and is_binary(host) and host != "" ->
        case String.downcase(scheme) do
          scheme when scheme in ["http", "https"] ->
            host
            |> String.downcase()
            |> strip_www()
            |> with_port(uri.port, scheme)

          _other ->
            nil
        end

      _uri ->
        nil
    end
  end

  defp strip_www("www." <> rest = host) do
    if String.contains?(rest, "."), do: rest, else: host
  end

  defp strip_www(host), do: host

  defp with_port(host, nil, _scheme), do: host
  defp with_port(host, 80, "http"), do: host
  defp with_port(host, 443, "https"), do: host
  defp with_port(host, port, _scheme), do: "#{host}:#{port}"

  defp present(value) do
    case String.trim(value) do
      "" -> nil
      trimmed -> trimmed
    end
  end
end
