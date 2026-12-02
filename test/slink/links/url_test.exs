defmodule Slink.Links.UrlTest do
  use ExUnit.Case, async: true

  alias Slink.Links.Url

  describe "parse/1" do
    test "normalizes scheme, host, default port, fragment, path, and tracking parameters" do
      raw = "HTTP://www.Example.com:80/Path/?utm_source=x&b=2&a=1#section"

      assert {:ok, parsed} = Url.parse(raw)

      assert parsed.key == "http://example.com/Path?a=1&b=2"
      # `raw` is stored and displayed verbatim; only the key is normalized.
      assert parsed.raw == raw
      assert parsed.scheme == "http"
      assert parsed.host == "example.com"
      assert parsed.origin == "http://example.com"
    end

    test "keeps the raw input as-is and normalizes only the key" do
      raw = "  HTTPS://Example.com/articles/1/  "

      assert {:ok, parsed} = Url.parse(raw)

      # Surrounding whitespace is trimmed; everything else is preserved.
      assert parsed.raw == "HTTPS://Example.com/articles/1/"
      assert parsed.key == "https://example.com/articles/1"
    end

    test "keeps non-default ports and IPv6 hosts" do
      assert {:ok, parsed} = Url.parse("http://[::1]:4000/a")
      assert parsed.key == "http://[::1]:4000/a"
      assert parsed.host == "[::1]:4000"

      assert {:ok, parsed} = Url.parse("https://example.com:8443/a")
      assert parsed.key == "https://example.com:8443/a"
      assert parsed.host == "example.com:8443"
    end

    test "removes tracking parameters and keeps meaningful ones" do
      assert {:ok, parsed} =
               Url.parse("https://example.com/?gclid=1&UTM_campaign=x&page=2&q=hello&fbclid=2")

      assert parsed.key == "https://example.com?page=2&q=hello"
    end

    test "treats root and a trailing slash as the same URL" do
      {:ok, without_slash} = Url.parse("https://example.com")
      {:ok, with_slash} = Url.parse("https://example.com/")

      assert without_slash.key == with_slash.key
    end

    test "keeps the trailing slash in raw but drops it from the key" do
      assert {:ok, %{raw: "https://example.com/", key: "https://example.com"}} =
               Url.parse("https://example.com/")

      assert {:ok,
              %{raw: "https://example.com/articles/1/", key: "https://example.com/articles/1"}} =
               Url.parse("https://example.com/articles/1/")
    end

    test "keeps queries and fragments untouched in raw" do
      assert {:ok, %{raw: "https://example.com?next=/"}} =
               Url.parse("https://example.com?next=/")

      # The fragment is dropped from the key but kept in the stored URL.
      assert {:ok, %{raw: "https://example.com/#top/", key: "https://example.com"}} =
               Url.parse("https://example.com/#top/")
    end

    test "merges www hosts but keeps single-label www hosts intact" do
      assert {:ok, %{key: "https://example.com/a", host: "example.com"}} =
               Url.parse("https://www.example.com/a")

      assert {:ok, %{key: "http://www.localhost/a", host: "www.localhost"}} =
               Url.parse("http://www.localhost/a")
    end

    test "drops userinfo and normalizes percent encoding" do
      assert {:ok, %{key: "https://example.com/~user/%2F"}} =
               Url.parse("https://user:secret@example.com/%7euser/%2f")

      assert {:ok, %{key: "https://example.com/~user/%2F"}} =
               Url.parse("https://EXAMPLE.com/%7Euser/%2F")
    end

    test "rejects unsupported schemes, missing hosts, and whitespace" do
      assert {:error, :unsupported_scheme} = Url.parse("ftp://example.com/a")
      assert {:error, :unsupported_scheme} = Url.parse("file:///etc/passwd")
      assert {:error, :missing_host} = Url.parse("http:///missing")
      assert {:error, :whitespace} = Url.parse("https://example.com/a b")
      assert {:error, :invalid} = Url.parse("not-a-url")
      assert {:error, :empty} = Url.parse("   ")
    end
  end

  describe "parse/1 idempotency" do
    test "returns an already parsed URL unchanged" do
      {:ok, parsed} = Url.parse("https://example.com/a/")

      assert {:ok, ^parsed} = Url.parse(parsed)
      assert {:ok, ^parsed} = Url.parse_for_changeset(parsed)
    end
  end

  describe "parse_for_changeset/1" do
    test "wraps failures as an invalid :url attribute with a readable message" do
      assert {:error, %Ash.Error.Changes.InvalidAttribute{} = error} =
               Url.parse_for_changeset("ftp://example.com/a")

      assert error.message == "must use http or https"
    end

    test "returns the parsed value on success" do
      assert {:ok, %Url{key: "https://example.com/a"}} =
               Url.parse_for_changeset("https://example.com/a/")
    end
  end

  describe "to_link_attrs/2" do
    test "keeps accepted params and replaces url with raw" do
      {:ok, parsed} = Url.parse("https://example.com/a/")

      attrs =
        Url.to_link_attrs(parsed, %{
          title: "Title",
          desc: "Desc",
          visibility: :public,
          tag_names: ["elixir"],
          url: "https://attacker.example/",
          unknown: "dropped"
        })

      assert attrs == %{
               title: "Title",
               desc: "Desc",
               visibility: :public,
               tag_names: ["elixir"],
               url: "https://example.com/a/"
             }

      # `key` is derived from the stored URL by the resource action.
      assert Url.parse(attrs.url) == {:ok, parsed}
    end
  end
end
