# frozen_string_literal: true

require "test_helper"

class CrawlscopeStructuredDataAuditTest < Minitest::Test
  def test_required_types_are_checked_by_sitemap_and_direct_audits
    required_types = ->(url) { URI(url).path.start_with?("/guides/") ? [["Article", "BlogPosting", "NewsArticle"]] : [] }
    cases = [
      ["/guides/test", {"@type" => "WebPage"}, false],
      ["/features/test", {"@type" => "WebPage"}, true],
      ["/guides/test", {"@graph" => [{"@type" => "BlogPosting", "headline" => "A guide"}], "@type" => "WebPage"}, true],
      ["/guides/test", {"@type" => ["WebPage", "Article"], "headline" => "A guide"}, true],
      ["/guides/test", {"@type" => "ItemList", "itemListElement" => [{"@type" => "Article", "headline" => "Another guide"}]}, false]
    ]

    cases.each do |path, data, expected_ok|
      page = html_page(url: "https://example.com#{path}", body: %(<script type="application/ld+json">#{JSON.generate(data)}</script>))
      browser = FakeBrowser.new(page: page)
      config = Crawlscope::Configuration.new
      config.browser_factory = -> { -> { browser } }
      config.renderer = :browser
      config.output = StringIO.new
      config.required_structured_data_types = required_types
      outcome = Crawlscope::StructuredData::Check.new(configuration: config).call(urls: [page.url])
      issues = Crawlscope::IssueCollection.new
      config.rule_registry.rules_for([:structured_data]).first.call(urls: [page.url], pages: [page], issues: issues,
        context: {schema_registry: config.schema_registry})

      assert_equal expected_ok, outcome.ok?, data.inspect
      expected_codes = expected_ok ? [] : [:structured_data_missing_required_type]
      expected_codes.unshift(:structured_data_unsupported_type) if data["@type"] == "ItemList"
      assert_equal expected_codes, issues.map(&:code), data.inspect
      unless expected_ok
        assert_equal "page", outcome.entries.first.errors.first.fetch(:source)
        assert_equal "Article or BlogPosting or NewsArticle", outcome.entries.first.errors.first.fetch(:type)
      end
    end
  end

  def test_sitemap_and_direct_audits_agree_on_structured_data_validity
    cases = [
      ["<h1>No markup</h1>", :missing_structured_data],
      ['<script type="application/ld+json">{</script>', :structured_data_parse_error],
      ['<script type="application/ld+json">{"name":"Untyped"}</script>', :structured_data_missing_type],
      ['<script type="application/ld+json">{"@type":"WebPage","@graph":[{"name":"Untyped"}]}</script>', :structured_data_missing_type],
      ['<script type="application/ld+json">{"@type":"Article"}</script>', :structured_data_schema_error],
      ['<script type="application/ld+json">{"@type":"WebPage","name":"Example"}</script>', nil],
      ['<div itemscope itemtype="https://schema.org/WebPage"><span itemprop="name">Example</span></div>', nil]
    ]
    registry = Crawlscope::SchemaRegistry.default
    cases.each do |body, expected_code|
      page = html_page(url: "https://example.com/page", body: body)
      browser = FakeBrowser.new(page: page)
      outcome = Crawlscope::StructuredData::Audit.new(browser_factory: -> { browser }, renderer: :browser,
        schema_registry: registry, timeout_seconds: 20).call(urls: [page.url])
      issues = Crawlscope::IssueCollection.new
      Crawlscope::Rules::StructuredData.new.call(urls: [page.url], pages: [page], issues: issues, context: {schema_registry: registry})

      assert_equal expected_code.nil?, outcome.ok?, body
      assert_equal expected_code ? [expected_code] : [], issues.map(&:code), body
      assert_equal outcome.ok?, Crawlscope::StructuredData::Report.new(outcome).all_valid?
      schema_issue = issues.find { |issue| issue.code == :structured_data_schema_error }
      assert_equal schema_issue.details[:errors], outcome.entries.first.errors.first[:errors] if schema_issue
      assert browser.closed
    end
  end

  def test_warnings_are_reported_without_failing_either_audit
    dataset = {
      "@type" => "Dataset",
      "name" => "Rating dataset",
      "description" => "Aggregated ratings and review counts across local businesses.",
      "distribution" => {"@type" => "DataDownload", "contentUrl" => "https://example.com/data.csv"}
    }
    data = [dataset, {"@type" => "UnsupportedThing"}]
    page = html_page(url: "https://example.com/data", body: %(<script type="application/ld+json">#{JSON.generate(data)}</script>))
    config = Crawlscope::Configuration.new
    config.browser_factory = -> { -> { FakeBrowser.new(page: page) } }
    config.renderer = :browser
    config.output = StringIO.new

    outcome = Crawlscope::StructuredData::Check.new(configuration: config).call(urls: [page.url], summary: true)
    assert outcome.ok?
    entry = outcome.entries.first
    assert_empty entry.errors
    warnings = entry.warnings
    assert_includes warnings.map { |warning| warning[:code] }, :structured_data_unsupported_type
    assert_includes warnings.flat_map { |warning| warning[:errors].map { |error| error[:field] } }, "license"
    assert_includes warnings.flat_map { |warning| warning[:errors].map { |error| error[:field] } }, "encodingFormat"
    assert_includes config.output.string, "1 of 1 URLs have validation warnings."
    assert_includes config.output.string, "Dataset.license: is recommended"
    assert_includes config.output.string, "UnsupportedThing.@type: has no registered validation schema"
    assert_equal warnings, Crawlscope::StructuredData::Report.new(outcome).results.fetch(page.url).fetch(:validation_warnings)

    issues = Crawlscope::IssueCollection.new
    config.rule_registry.rules_for([:structured_data]).first.call(urls: [page.url], pages: [page], issues: issues,
      context: {schema_registry: config.schema_registry})
    assert_equal warnings.map { |warning| warning[:code] }.sort, issues.map(&:code).sort
    assert issues.all? { |issue| issue.severity == :warning }
  end

  class FakeBrowser
    attr_reader :closed

    def initialize(page:)
      @page = page
      @closed = false
    end

    def close
      @closed = true
    end

    def fetch(_url)
      @page
    end
  end

  def test_reports_schema_errors_for_invalid_article_markup
    page = html_page(
      url: "https://example.com/articles/test",
      body: <<~HTML
        <html>
          <head>
            <script type="application/ld+json">
              {"@context":"https://schema.org","@type":"Article"}
            </script>
          </head>
        </html>
      HTML
    )
    browser = FakeBrowser.new(page: page)
    audit = Crawlscope::StructuredData::Audit.new(
      browser_factory: -> { browser },
      renderer: :browser,
      schema_registry: Crawlscope::SchemaRegistry.default,
      timeout_seconds: 20
    )

    result = audit.call(urls: [page.url])

    refute result.ok?
    assert_equal 1, result.entries.size
    assert_equal "Article", result.entries.first.errors.first[:type]
    assert browser.closed
  end

  def test_reports_fetch_errors_for_non_success_statuses
    page = Crawlscope::Page.new(
      url: "https://example.com/missing",
      normalized_url: "https://example.com/missing",
      final_url: "https://example.com/missing",
      normalized_final_url: "https://example.com/missing",
      status: 404,
      headers: {"content-type" => "text/html"},
      body: "",
      doc: Nokogiri::HTML("")
    )
    browser = FakeBrowser.new(page: page)
    audit = Crawlscope::StructuredData::Audit.new(
      browser_factory: -> { browser },
      renderer: :browser,
      schema_registry: Crawlscope::SchemaRegistry.default,
      timeout_seconds: 20
    )

    result = audit.call(urls: [page.url])

    refute result.ok?
    assert_equal "Non-success status", result.entries.first.fetch_error
  end

  def test_skips_non_html_responses_without_treating_them_as_missing_data
    page = Crawlscope::Page.new(
      url: "https://example.com/feed.xml",
      normalized_url: "https://example.com/feed.xml",
      final_url: "https://example.com/feed.xml",
      normalized_final_url: "https://example.com/feed.xml",
      status: 200,
      headers: {"content-type" => "application/xml"},
      body: "<feed></feed>",
      doc: nil
    )
    browser = FakeBrowser.new(page: page)
    audit = Crawlscope::StructuredData::Audit.new(
      browser_factory: -> { browser },
      renderer: :browser,
      schema_registry: Crawlscope::SchemaRegistry.default,
      timeout_seconds: 20
    )

    result = audit.call(urls: [page.url])

    assert result.ok?
    assert_equal "application/xml", result.entries.first.content_type
    assert_equal "non-html", result.entries.first.skipped_reason
    assert_predicate result.entries.first, :structured_data_found?
  end

  private

  def html_page(url:, body:)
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
