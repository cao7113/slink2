defmodule Slink.Links.UrlTitleTest do
  use ExUnit.Case, async: true

  alias Slink.Links.UrlTitle

  describe "derive/1" do
    test "joins every path segment" do
      assert UrlTitle.derive("https://example.com/path/to/page.html") == "Path to page"
      assert UrlTitle.derive("https://example.com/blog/getting-started") == "Blog getting started"
    end

    test "keeps numbers and opaque identifiers as part of the title" do
      assert UrlTitle.derive("https://example.com/articles/1/") == "Articles 1"
      assert UrlTitle.derive("https://example.com/2026/11") == "2026 11"
      assert UrlTitle.derive("https://example.com/a/3f2a9c1b8d") == "A 3f2a9c1b8d"
    end

    test "decodes percent-encoded segments" do
      assert UrlTitle.derive("https://example.com/%E6%96%87%E7%AB%A0/") == "文章"
    end

    test "ignores query strings and fragments" do
      assert UrlTitle.derive("https://example.com/news/2026/11/launch?utm_source=x#top") ==
               "News 2026 11 launch"
    end

    test "strips common extensions but keeps others" do
      assert UrlTitle.derive("https://example.com/docs/guide.html") == "Docs guide"
      assert UrlTitle.derive("https://example.com/files/report.pdf") == "Files report.pdf"
    end

    test "drops trailing default file names" do
      assert UrlTitle.derive("https://example.com/docs/index.html") == "Docs"
      assert UrlTitle.derive("https://example.com/index.html") == "example.com"
    end

    test "falls back to the host when the path is empty" do
      assert UrlTitle.derive("https://example.com/") == "example.com"
      assert UrlTitle.derive("https://www.example.com") == "example.com"
      assert UrlTitle.derive("https://example.com:8443/") == "example.com:8443"
    end

    test "capitalizes only the first grapheme" do
      assert UrlTitle.derive("https://example.com/iPhone-review") == "IPhone review"
    end

    test "normalizes separators and duplicate slashes" do
      assert UrlTitle.derive("https://example.com//a_b+c//") == "A b c"
    end

    test "falls back to the raw URL when it cannot be normalized" do
      assert UrlTitle.derive("ftp://example.com/a") == "ftp://example.com/a"
      assert UrlTitle.derive("not a url") == "not a url"
    end

    test "truncates long titles to 300 characters" do
      segment = String.duplicate("a", 400)
      title = UrlTitle.derive("https://example.com/#{segment}")

      assert String.length(title) == 300
    end

    test "never returns an empty title" do
      assert UrlTitle.derive("   ") == "Untitled"
    end
  end
end
