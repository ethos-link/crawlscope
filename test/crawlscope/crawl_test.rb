# frozen_string_literal: true

require "test_helper"

class CrawlscopeCrawlTest < Minitest::Test
  class RecordingExecutor
    attr_reader :batches

    def initialize
      @batches = []
    end

    def call(urls)
      @batches << urls
      urls.map { |url| yield(url) }
    end
  end

  class PageMapFetcher
    attr_reader :closed

    def initialize(pages)
      @pages = pages
      @closed = false
    end

    def close
      @closed = true
    end

    def fetch(url)
      @pages.fetch(url)
    end
  end

  def setup
    @tmp_dir = Dir.mktmpdir
    @sitemap_path = File.join(@tmp_dir, "sitemap.xml")
  end

  def teardown
    FileUtils.rm_rf(@tmp_dir)
  end

  def test_fetches_nofollow_query_targets_separately_from_cached_sitemap_pages
    File.write(@sitemap_path, '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9"><url><loc>https://example.com/pricing</loc></url></urlset>')
    stub_request(:get, "https://example.com/pricing").to_return(
      headers: {"Content-Type" => "text/html"}, body: '<a href="/pricing?sample=cafe#demo" rel="nofollow">Demo</a>'
    )
    filtered = stub_request(:get, "https://example.com/pricing?sample=cafe").to_return(
      headers: {"Content-Type" => "text/html", "X-Robots-Tag" => "noindex, follow"}, body: "Demo"
    )

    result = Crawlscope::Crawl.new(
      base_url: "https://example.com", sitemap_path: @sitemap_path,
      rules: [Crawlscope::Rules::Links.new], schema_registry: Crawlscope::SchemaRegistry.default
    ).call

    assert_requested filtered
    assert_empty result.issues.to_a
  end

  def test_pagination_supplies_link_evidence_without_validating_the_pages_as_sitemap_entries
    origin = "https://example.com"
    paths = ["/", "/catalog", "/product"]
    File.write(@sitemap_path, %(<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">#{paths.map { |path| "<url><loc>#{origin}#{path}</loc></url>" }.join}</urlset>))
    headers = {"Content-Type" => "text/html"}
    stub_request(:get, "#{origin}/").to_return(headers: headers, body: '<a href="/catalog">Catalog</a>')
    stub_request(:get, "#{origin}/catalog").to_return(headers: headers,
      body: '<a rel="next" href="?after=one#results">More</a>')
    pagination = stub_request(:get, "#{origin}/catalog?after=one").to_return(headers: headers,
      body: '<a rel="next" href="?after=two">More</a>')
    stub_request(:get, "#{origin}/catalog?after=two").to_return(headers: headers,
      body: '<a href="/product">Product</a><a rel="next" href="?after=one">Cycle</a>')
    stub_request(:get, "#{origin}/product").to_return(headers: headers, body: "<h1>Product</h1>")

    result = Crawlscope::Crawl.new(
      base_url: origin, sitemap_path: @sitemap_path, pagination_parameters: ["after"],
      rules: [Crawlscope::Rules::Links.new, Crawlscope::Rules::Metadata.new],
      schema_registry: Crawlscope::SchemaRegistry.default
    ).call
    report = Crawlscope::LinkMap::Audit.new(base_url: origin, pagination_parameters: ["after"])
      .from_pages(urls: result.urls, pages: result.pages)
    product = report.to_h.fetch(:nodes).find { |node| node.fetch(:url) == "#{origin}/product" }

    assert_equal 4, product.fetch(:click_depth)
    assert_requested pagination, times: 1
    assert result.issues.none? { |issue| issue.code == :orphan_page && issue.url == "#{origin}/product" }
    assert result.issues.none? { |issue| issue.category == :metadata && issue.url.include?("?after=") }
  end

  def test_reports_a_broken_sitemap_url_once_and_keeps_its_link_source
    origin = "https://example.com"
    File.write(@sitemap_path, %(<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9"><url><loc>#{origin}/</loc></url><url><loc>#{origin}/gone</loc></url></urlset>))
    stub_request(:get, "#{origin}/").to_return(headers: {"Content-Type" => "text/html"}, body: '<a href="/gone">Gone</a>')
    stub_request(:get, "#{origin}/gone").to_return(status: 404)

    result = Crawlscope::Crawl.new(
      base_url: origin, sitemap_path: @sitemap_path, rules: [Crawlscope::Rules::Links.new],
      schema_registry: Crawlscope::SchemaRegistry.default
    ).call

    findings = result.issues.select { |issue| issue.url == "#{origin}/gone" }
    assert_equal [:unexpected_status], findings.map(&:code)
    assert_equal ["#{origin}/"], findings.first.details.fetch(:source_urls)
  end

  def test_http_renderer_defaults_to_async_executor
    crawl = Crawlscope::Crawl.new(
      base_url: "https://example.com",
      sitemap_path: @sitemap_path,
      rules: [],
      schema_registry: Crawlscope::SchemaRegistry.default
    )

    assert_equal :async, crawl.instance_variable_get(:@fetch_executor)
  end

  def test_browser_renderer_defaults_to_threaded_executor
    crawl = Crawlscope::Crawl.new(
      base_url: "https://example.com",
      sitemap_path: @sitemap_path,
      rules: [],
      schema_registry: Crawlscope::SchemaRegistry.default,
      renderer: :browser
    )

    assert_equal :threaded, crawl.instance_variable_get(:@fetch_executor)
  end

  def test_returns_ok_when_metadata_is_valid
    File.write(
      @sitemap_path,
      <<~XML
        <?xml version="1.0" encoding="UTF-8"?>
        <urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
          <url><loc>https://example.com/pricing</loc></url>
        </urlset>
      XML
    )

    stub_request(:get, "https://example.com/pricing")
      .to_return(
        status: 200,
        headers: {"Content-Type" => "text/html"},
        body: <<~HTML
          <html>
            <head>
              <title>Pricing</title>
              <meta name="description" content="Plans for hotels and restaurants that need practical software checks, clear metadata, and dependable search previews.">
              <link rel="canonical" href="https://example.com/pricing">
              <meta property="og:title" content="Pricing">
              <meta property="og:description" content="Plans for hotels and restaurants that need practical software checks, clear metadata, and dependable search previews.">
              <meta property="og:url" content="https://example.com/pricing">
              <meta property="og:type" content="website">
              <meta property="og:image" content="https://example.com/icon.png">
              <script type="application/ld+json">
                {"@context":"https://schema.org","@type":"WebSite","name":"Example","url":"https://example.com"}
              </script>
            </head>
            <body>
              <main>
                <h1>Pricing</h1>
                <p>#{Array.new(260) { |index| "pricing#{index}" }.join(" ")}</p>
              </main>
            </body>
          </html>
        HTML
      )

    result = Crawlscope::Crawl.new(
      base_url: "https://example.com",
      sitemap_path: @sitemap_path,
      rules: Crawlscope::RuleRegistry.default(site_name: "Example").rules,
      schema_registry: Crawlscope::SchemaRegistry.default,
      fetch_executor: :threaded
    ).call

    assert result.ok?
    assert_empty result.issues.to_a
  end

  def test_collects_metadata_issues_for_invalid_page
    File.write(
      @sitemap_path,
      <<~XML
        <?xml version="1.0" encoding="UTF-8"?>
        <urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
          <url><loc>https://example.com/about</loc></url>
        </urlset>
      XML
    )

    stub_request(:get, "https://example.com/about")
      .to_return(
        status: 200,
        headers: {"Content-Type" => "text/html"},
        body: <<~HTML
          <html>
            <head>
              <title>Example About Example</title>
              <meta name="description" content="#{"a" * 161}">
            </head>
            <body>
              <main>
                <p>About</p>
              </main>
            </body>
          </html>
        HTML
      )

    result = Crawlscope::Crawl.new(
      base_url: "https://example.com",
      sitemap_path: @sitemap_path,
      rules: Crawlscope::RuleRegistry.default(site_name: "Example").rules,
      schema_registry: Crawlscope::SchemaRegistry.default,
      fetch_executor: :threaded
    ).call

    assert result.ok?
    assert_equal %i[
      incomplete_open_graph_tags
      meta_description_too_long
      missing_canonical
      missing_h1
      missing_structured_data
      thin_visible_text
      title_repeats_site_name
    ].sort, result.issues.to_a.map(&:code).uniq.sort
  end

  def test_profile_token_reaches_remote_sitemap_and_page_requests
    sitemap_request = stub_request(:get, "https://example.com/sitemap.xml")
      .with(headers: {"X-Profile-Token" => "profile-token"})
      .to_return(
        status: 200,
        body: <<~XML
          <?xml version="1.0" encoding="UTF-8"?>
          <urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
            <url><loc>https://example.com/about</loc></url>
          </urlset>
        XML
      )
    page_request = stub_request(:get, "https://example.com/about")
      .with(headers: {"X-Profile-Token" => "profile-token"})
      .to_return(status: 200, body: "<html><body>About</body></html>")

    Crawlscope::Crawl.new(
      base_url: "https://example.com",
      sitemap_path: "https://example.com/sitemap.xml",
      rules: [],
      schema_registry: Crawlscope::SchemaRegistry.default,
      fetch_executor: :threaded,
      profile_token: "profile-token"
    ).call

    assert_requested sitemap_request
    assert_requested page_request
  end

  def test_uses_browser_when_renderer_is_browser
    File.write(
      @sitemap_path,
      <<~XML
        <?xml version="1.0" encoding="UTF-8"?>
        <urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
          <url><loc>https://example.com/pricing</loc></url>
        </urlset>
      XML
    )

    fake_browser = Class.new do
      attr_reader :closed, :urls

      def initialize
        @closed = false
        @urls = []
      end

      def close
        @closed = true
      end

      def fetch(url)
        @urls << url

        body = <<~HTML
          <html>
            <head>
              <title>Pricing</title>
              <meta name="description" content="Plans for hotels and restaurants that need practical software checks, clear metadata, and dependable search previews.">
              <link rel="canonical" href="https://example.com/pricing">
              <meta property="og:title" content="Pricing">
              <meta property="og:description" content="Plans for hotels and restaurants that need practical software checks, clear metadata, and dependable search previews.">
              <meta property="og:url" content="https://example.com/pricing">
              <meta property="og:type" content="website">
              <meta property="og:image" content="https://example.com/icon.png">
              <script type="application/ld+json">
                {"@context":"https://schema.org","@type":"WebSite","name":"Example","url":"https://example.com"}
              </script>
            </head>
            <body>
              <main>
                <h1>Pricing</h1>
                <p>#{Array.new(260) { |index| "pricing#{index}" }.join(" ")}</p>
              </main>
            </body>
          </html>
        HTML

        Crawlscope::Page.new(
          url: url,
          normalized_url: url,
          final_url: url,
          normalized_final_url: url,
          status: 200,
          headers: {"content-type" => "text/html"},
          body: body,
          doc: Nokogiri::HTML(body)
        )
      end
    end.new

    result = Crawlscope::Crawl.new(
      base_url: "https://example.com",
      sitemap_path: @sitemap_path,
      rules: Crawlscope::RuleRegistry.default(site_name: "Example").rules,
      schema_registry: Crawlscope::SchemaRegistry.default,
      renderer: :browser,
      browser_factory: -> { fake_browser }
    ).call

    assert result.ok?
    assert_equal ["https://example.com/pricing"], fake_browser.urls
    assert fake_browser.closed
  end

  def test_async_executor_requires_http_renderer
    File.write(
      @sitemap_path,
      <<~XML
        <?xml version="1.0" encoding="UTF-8"?>
        <urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
          <url><loc>https://example.com/pricing</loc></url>
        </urlset>
      XML
    )

    error = assert_raises(Crawlscope::ConfigurationError) do
      Crawlscope::Crawl.new(
        base_url: "https://example.com",
        sitemap_path: @sitemap_path,
        rules: [],
        schema_registry: Crawlscope::SchemaRegistry.default,
        renderer: :browser,
        fetch_executor: :async
      ).call
    end

    assert_equal "Async fetch execution is only supported with http rendering", error.message
  end

  def test_reports_sitemap_redirect_url
    File.write(
      @sitemap_path,
      <<~XML
        <?xml version="1.0" encoding="UTF-8"?>
        <urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
          <url><loc>https://example.com/old</loc></url>
        </urlset>
      XML
    )

    stub_request(:get, "https://example.com/old")
      .to_return(status: 301, headers: {"Location" => "https://example.com/new"}, body: "")
    stub_request(:get, "https://example.com/new")
      .to_return(status: 200, headers: {"Content-Type" => "text/html"}, body: "<html><body>Moved</body></html>")

    result = Crawlscope::Crawl.new(
      base_url: "https://example.com",
      sitemap_path: @sitemap_path,
      rules: [],
      schema_registry: Crawlscope::SchemaRegistry.default,
      fetch_executor: :threaded
    ).call

    assert_includes result.issues.to_a.map(&:code), :sitemap_redirect_url
  end

  def test_reports_redirects_without_duplicate_destination_content
    File.write(
      @sitemap_path,
      <<~XML
        <?xml version="1.0" encoding="UTF-8"?>
        <urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
          <url><loc>https://example.com/old</loc></url>
          <url><loc>https://example.com/alias</loc></url>
          <url><loc>https://example.com/new</loc></url>
        </urlset>
      XML
    )
    ["old", "alias"].each do |path|
      stub_request(:get, "https://example.com/#{path}")
        .to_return(status: 301, headers: {"Location" => "https://example.com/new"}, body: "")
    end
    body = %(<html><head><title>Current page</title><meta name="description" content="Current description"><link rel="canonical" href="https://example.com/new"></head><body>#{"Useful content " * 30}</body></html>)
    stub_request(:get, "https://example.com/new")
      .to_return(status: 200, headers: {"Content-Type" => "text/html"}, body: body)

    result = Crawlscope::Crawl.new(
      base_url: "https://example.com",
      sitemap_path: @sitemap_path,
      rules: [Crawlscope::Rules::Uniqueness.new, Crawlscope::Rules::Metadata.new],
      schema_registry: Crawlscope::SchemaRegistry.default,
      fetch_executor: :threaded
    ).call

    assert_equal 3, result.pages.size
    assert_equal ["https://example.com/old", "https://example.com/alias"], result.issues.select { |issue| issue.code == :sitemap_redirect_url }.map(&:url)
    refute_includes result.issues.to_a.map(&:code), :redirected_page
    assert_empty result.issues.select { |issue| issue.category == :uniqueness }
    assert_empty result.issues.select { |issue| [:canonical_mismatch, :non_canonical_page_in_sitemap].include?(issue.code) }
    assert_equal 1, result.issues.count { |issue| issue.code == :meta_description_too_short }
  end

  def test_resolves_uncrawled_link_targets_as_a_bounded_batch
    File.write(
      @sitemap_path,
      <<~XML
        <?xml version="1.0" encoding="UTF-8"?>
        <urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">
          <url><loc>https://example.com/guide</loc></url>
        </urlset>
      XML
    )

    executor = RecordingExecutor.new
    fetcher = PageMapFetcher.new(
      "https://example.com/guide" => page(
        "https://example.com/guide",
        "<main><a href=\"/one\">One</a><a href=\"/two\">Two</a></main>"
      ),
      "https://example.com/one" => page("https://example.com/one", "<main>One</main>"),
      "https://example.com/two" => page("https://example.com/two", "<main>Two</main>")
    )

    Crawlscope::Crawl.new(
      base_url: "https://example.com",
      sitemap_path: @sitemap_path,
      rules: [Crawlscope::Rules::Links.new],
      schema_registry: Crawlscope::SchemaRegistry.default,
      renderer: :browser,
      browser_factory: -> { fetcher },
      fetch_executor: executor,
      concurrency: 2
    ).call

    assert_equal(
      [
        ["https://example.com/guide"],
        ["https://example.com/one", "https://example.com/two"]
      ],
      executor.batches
    )
    assert fetcher.closed
  end

  private

  def page(url, body)
    Crawlscope::Page.new(
      url: url,
      normalized_url: url,
      final_url: url,
      normalized_final_url: url,
      status: 200,
      headers: {"content-type" => "text/html"},
      body: body,
      doc: Nokogiri::HTML(body)
    )
  end
end
