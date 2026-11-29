defmodule Slink.Links.UrlNormalizerTest do
  use ExUnit.Case, async: true

  alias Slink.Links.UrlNormalizer

  test "normalizes scheme, host, default port, fragment, path, and tracking parameters" do
    url = "HTTP://www.Example.com:80/Path/?utm_source=x&b=2&a=1#section"

    assert {:ok, normalized} = UrlNormalizer.normalize(url)

    assert normalized.key == "http://example.com/Path?a=1&b=2"
    assert normalized.url == url
    assert normalized.scheme == "http"
    assert normalized.host == "example.com"
    assert normalized.origin == "http://example.com"
  end

  test "keeps non-default ports and IPv6 hosts" do
    assert {:ok, %{key: "http://[::1]:4000/a", host: "[::1]:4000"}} =
             UrlNormalizer.normalize("http://[::1]:4000/a")

    assert {:ok, %{key: "https://example.com:8443/a", host: "example.com:8443"}} =
             UrlNormalizer.normalize("https://example.com:8443/a")
  end

  test "removes tracking parameters and keeps meaningful ones" do
    assert {:ok, %{key: "https://example.com?page=2&q=hello"}} =
             UrlNormalizer.normalize(
               "https://example.com/?gclid=1&UTM_campaign=x&page=2&q=hello&fbclid=2"
             )
  end

  test "treats root and a trailing slash as the same URL" do
    {:ok, without_slash} = UrlNormalizer.normalize("https://example.com")
    {:ok, with_slash} = UrlNormalizer.normalize("https://example.com/")

    assert without_slash.key == with_slash.key
  end

  test "stores the url without a trailing slash" do
    assert {:ok, %{url: "https://example.com", key: "https://example.com"}} =
             UrlNormalizer.normalize("https://example.com/")

    assert {:ok, %{url: "https://example.com/articles/1", key: "https://example.com/articles/1"}} =
             UrlNormalizer.normalize("https://example.com/articles/1/")
  end

  test "keeps trailing slashes inside queries and fragments" do
    assert {:ok, %{url: "https://example.com?next=/"}} =
             UrlNormalizer.normalize("https://example.com?next=/")

    assert {:ok, %{url: "https://example.com/#top/"}} =
             UrlNormalizer.normalize("https://example.com/#top/")
  end

  test "merges www hosts but keeps single-label www hosts intact" do
    assert {:ok, %{key: "https://example.com/a", host: "example.com"}} =
             UrlNormalizer.normalize("https://www.example.com/a")

    assert {:ok, %{key: "http://www.localhost/a", host: "www.localhost"}} =
             UrlNormalizer.normalize("http://www.localhost/a")
  end

  test "drops userinfo and normalizes percent encoding" do
    assert {:ok, %{key: "https://example.com/~user/%2F"}} =
             UrlNormalizer.normalize("https://user:secret@example.com/%7euser/%2f")

    assert {:ok, %{key: "https://example.com/~user/%2F"}} =
             UrlNormalizer.normalize("https://EXAMPLE.com/%7Euser/%2F")
  end

  test "rejects unsupported schemes, missing hosts, and whitespace" do
    assert {:error, :unsupported_scheme} = UrlNormalizer.normalize("ftp://example.com/a")
    assert {:error, :unsupported_scheme} = UrlNormalizer.normalize("file:///etc/passwd")
    assert {:error, :missing_host} = UrlNormalizer.normalize("http:///missing")
    assert {:error, :whitespace} = UrlNormalizer.normalize("https://example.com/a b")
    assert {:error, :invalid} = UrlNormalizer.normalize("not-a-url")
    assert {:error, :empty} = UrlNormalizer.normalize("   ")
  end
end
