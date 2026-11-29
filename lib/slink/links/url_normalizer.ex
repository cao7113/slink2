defmodule Slink.Links.UrlNormalizer do
  @moduledoc """
  Builds the canonical `url_key` used for global link uniqueness.

  The normalized key keeps the URL's identity while removing differences that
  do not describe a different resource:

    * only `http` and `https` are accepted
    * scheme and host are lowercased
    * a leading `www.` is removed from public hosts
    * userinfo (`user:pass@`) and fragments (`#...`) are dropped
    * default ports (`:80` for http, `:443` for https) are dropped
    * path trailing slashes are dropped from the key and from the stored URL
    * tracking query parameters are removed and the remaining parameters are
      sorted
    * percent-encoded unreserved characters are decoded and all other percent
      escapes are uppercased

  The original URL is stored separately by the caller; this module only
  produces the comparison key and the derived site information.
  """

  @tracking_keys ~w(
    fbclid gclid gbraid wbraid msclkid yclid
    _ga _gl mc_cid mc_eid igshid mkt_tok
  )

  @type normalized :: %{
          url: String.t(),
          key: String.t(),
          scheme: String.t(),
          host: String.t(),
          origin: String.t()
        }

  @doc """
  Normalizes `url`, returning the canonical key plus the derived site origin.
  """
  @spec normalize(String.t()) :: {:ok, normalized()} | {:error, atom()}
  def normalize(url) when is_binary(url) do
    url = url |> String.trim() |> strip_trailing_slash()

    cond do
      url == "" ->
        {:error, :empty}

      Regex.match?(~r/\s/, url) ->
        {:error, :whitespace}

      true ->
        url
        |> URI.parse()
        |> normalize_uri(url)
    end
  end

  def normalize(_url), do: {:error, :invalid}

  @doc """
  Normalizes `url` like `normalize/1`, but converts a failure into an
  `Ash.Error.Changes.InvalidAttribute` on the `:url` field, ready to be
  returned from an action or added to a changeset.
  """
  @spec normalize_for_changeset(String.t()) :: {:ok, normalized()} | {:error, Exception.t()}
  def normalize_for_changeset(url) do
    case normalize(url) do
      {:ok, normalized} ->
        {:ok, normalized}

      {:error, reason} ->
        {:error,
         Ash.Error.Changes.InvalidAttribute.exception(
           field: :url,
           value: url,
           message: error_message(reason)
         )}
    end
  end

  @doc """
  Returns the user-facing message for an error reason returned by `normalize/1`.
  """
  @spec error_message(atom()) :: String.t()
  def error_message(:empty), do: "is required"
  def error_message(:whitespace), do: "must not contain whitespace"
  def error_message(:unsupported_scheme), do: "must use http or https"
  def error_message(:missing_host), do: "must include a host"
  def error_message(:invalid_query), do: "contains an invalid query string"
  def error_message(_reason), do: "is not a valid URL"

  # A trailing slash never changes which resource a URL points at, so it is
  # dropped from the stored URL as well as from the key. Queries and fragments
  # are left alone so a value that happens to end in `/` (for example
  # `?next=/`) is never rewritten.
  defp strip_trailing_slash(url) do
    case URI.parse(url) do
      %URI{query: nil, fragment: nil} -> String.replace(url, ~r{/+\z}, "")
      _other -> url
    end
  end

  defp normalize_uri(%URI{scheme: scheme} = uri, original) when is_binary(scheme) do
    case String.downcase(scheme) do
      scheme when scheme in ["http", "https"] ->
        normalize_http(uri, scheme, original)

      _other ->
        {:error, :unsupported_scheme}
    end
  end

  defp normalize_uri(_uri, _original), do: {:error, :invalid}

  defp normalize_http(%URI{host: host} = uri, scheme, original)
       when is_binary(host) and host != "" do
    host = normalize_host(host)

    with {:ok, query} <- normalize_query(uri.query) do
      port = uri.port
      site_host = site_host(host, port, scheme)
      path = normalize_path(uri.path)

      {:ok,
       %{
         url: original,
         key: build_key(scheme, host, port, path, query),
         scheme: scheme,
         host: site_host,
         origin: "#{scheme}://#{site_host}"
       }}
    end
  end

  defp normalize_http(_uri, _scheme, _original), do: {:error, :missing_host}

  defp normalize_host(host) do
    host
    |> String.downcase()
    |> String.trim_trailing(".")
    |> strip_www()
  end

  defp strip_www("www." <> rest = host) do
    # Only merge real domains. `www.localhost` and similar single-label hosts
    # keep the prefix, since dropping it would change the host entirely.
    if String.contains?(rest, "."), do: rest, else: host
  end

  defp strip_www(host), do: host

  defp site_host(host, port, scheme) do
    host = bracket_ipv6(host)

    case normalize_port(port, scheme) do
      nil -> host
      port -> "#{host}:#{port}"
    end
  end

  defp normalize_port(nil, _scheme), do: nil
  defp normalize_port(80, "http"), do: nil
  defp normalize_port(443, "https"), do: nil
  defp normalize_port(port, _scheme), do: port

  defp bracket_ipv6(host) do
    if String.contains?(host, ":") and not String.starts_with?(host, "[") do
      "[" <> host <> "]"
    else
      host
    end
  end

  defp normalize_path(nil), do: ""
  defp normalize_path(""), do: ""

  defp normalize_path(path) do
    path
    |> normalize_percent_encoding()
    |> strip_trailing_slashes()
  end

  defp strip_trailing_slashes("/"), do: ""
  defp strip_trailing_slashes(path), do: String.replace(path, ~r{/+\z}, "")

  defp normalize_percent_encoding(value) do
    Regex.replace(~r/%([0-9A-Fa-f]{2})/, value, fn _, hex ->
      byte = String.to_integer(hex, 16)

      if unreserved_byte?(byte) do
        <<byte>>
      else
        "%" <> String.upcase(hex)
      end
    end)
  end

  defp unreserved_byte?(byte)
       when byte in ?a..?z or byte in ?A..?Z or byte in ?0..?9 or
              byte in [?-, ?., ?_, ?~],
       do: true

  defp unreserved_byte?(_byte), do: false

  defp normalize_query(nil), do: {:ok, nil}
  defp normalize_query(""), do: {:ok, nil}

  defp normalize_query(query) do
    try do
      query
      |> URI.query_decoder()
      |> Enum.reject(fn {key, _value} -> tracking_key?(key) end)
      |> Enum.sort()
      |> case do
        [] -> {:ok, nil}
        pairs -> {:ok, URI.encode_query(pairs)}
      end
    rescue
      _error -> {:error, :invalid_query}
    end
  end

  defp tracking_key?(key) do
    key = String.downcase(key)
    String.starts_with?(key, "utm_") or key in @tracking_keys
  end

  defp build_key(scheme, host, port, path, query) do
    host = bracket_ipv6(host)

    port =
      case normalize_port(port, scheme) do
        nil -> ""
        port -> ":#{port}"
      end

    query = if query, do: "?#{query}", else: ""

    "#{scheme}://#{host}#{port}#{path}#{query}"
  end
end
