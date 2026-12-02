defmodule Slink.Links.Url.Normalizer do
  @moduledoc """
  Builds the normalized identity of a URL: its comparison `key` plus the derived
  site information (`scheme`, `host`, `origin`).

  Pure and self-contained: it trims the input, validates the scheme and host,
  and applies the rules documented in `docs/links-model.md` section 3.6. It
  knows nothing about the `Url` struct or about storage - `Slink.Links.Url`
  composes it.

  The key is what makes two spellings of the same resource compare equal:
  scheme and host are lowercased, a leading `www.` is merged, userinfo and
  fragments are dropped, default ports and path trailing slashes are removed,
  tracking query parameters are stripped and the rest are sorted, and percent
  escapes are canonicalized.
  """

  @tracking_keys ~w(
    fbclid gclid gbraid wbraid msclkid yclid
    _ga _gl mc_cid mc_eid igshid mkt_tok
  )

  @type parts :: %{
          key: String.t(),
          scheme: String.t(),
          host: String.t(),
          origin: String.t()
        }

  @doc """
  Normalizes `raw` (trimmed first) into `{:ok, parts}` or `{:error, reason}`.

  `reason` is one of `:empty`, `:whitespace`, `:unsupported_scheme`,
  `:missing_host`, `:invalid_query` or `:invalid`.
  """
  @spec normalize(String.t()) :: {:ok, parts()} | {:error, atom()}
  def normalize(raw) when is_binary(raw) do
    raw = String.trim(raw)

    cond do
      raw == "" ->
        {:error, :empty}

      Regex.match?(~r/\s/, raw) ->
        {:error, :whitespace}

      true ->
        raw
        |> URI.parse()
        |> parse_uri(raw)
    end
  end

  def normalize(_raw), do: {:error, :invalid}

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

  defp parse_uri(%URI{scheme: scheme} = uri, raw) when is_binary(scheme) do
    case String.downcase(scheme) do
      scheme when scheme in ["http", "https"] -> parse_http(uri, scheme, raw)
      _other -> {:error, :unsupported_scheme}
    end
  end

  defp parse_uri(_uri, _raw), do: {:error, :invalid}

  defp parse_http(%URI{host: host} = uri, scheme, _raw)
       when is_binary(host) and host != "" do
    host = normalize_host(host)

    with {:ok, query} <- normalize_query(uri.query) do
      port = uri.port
      site_host = site_host(host, port, scheme)
      path = normalize_path(uri.path)

      {:ok,
       %{
         key: build_key(scheme, host, port, path, query),
         scheme: scheme,
         host: site_host,
         origin: "#{scheme}://#{site_host}"
       }}
    end
  end

  defp parse_http(_uri, _scheme, _raw), do: {:error, :missing_host}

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
