# frozen_string_literal: true

require "test_helper"
require "crawlscope/tasks"

class PageSpeedTest < Minitest::Test
  URL = "https://example.com/pricing"
  PSI = "https://www.googleapis.com/pagespeedonline/v5/runPagespeed"
  CRUX = "https://chromeuxreport.googleapis.com/v1/records:queryRecord"

  def setup
    super
    @key = ENV["CRAWLSCOPE_GOOGLE_API_KEY"]
    ENV["CRAWLSCOPE_GOOGLE_API_KEY"] = "test-key"
  end

  def teardown
    super
    ENV["CRAWLSCOPE_GOOGLE_API_KEY"] = @key
  end

  def test_cli_measures_each_page_once_and_fails_on_poor_field_data
    lab = stub_request(:get, PSI).with(query: hash_including(url: URL, strategy: "mobile"), headers: {"X-Goog-Api-Key" => "test-key"}).to_return(body: lighthouse)
    field = stub_request(:post, CRUX).with(headers: {"X-Goog-Api-Key" => "test-key"}) do |r|
      body = JSON.parse(r.body)
      body["url"] == URL && body["formFactor"] == "PHONE" && !r.headers.key?("X-Profile-Token")
    end.to_return(body: record(lcp: 2500, inp: 501, cls: "0.25"))
    out = StringIO.new
    status = Crawlscope::Cli.start(["pagespeed", "--url", URL, "--url", URL], out: out)

    assert_equal 1, status
    assert_requested lab, times: 1
    assert_requested field, times: 1
    page = JSON.parse(out.string).fetch("pages").first
    assert_equal 0.96, page["lab_score"]
    assert_equal "complete", page["coverage"]
    assert_equal "good", page.dig("field", "largest_contentful_paint", "rating")
    assert_equal "poor", page.dig("field", "interaction_to_next_paint", "rating")
    assert_equal({"rating" => "needs_improvement", "p75" => 0.25}, page.dig("field", "cumulative_layout_shift"))
    refute_includes out.string, "test-key"
  end

  def test_rake_desktop_report_distinguishes_unavailable_field_data_from_a_passing_measurement
    stub_request(:get, PSI).with(query: hash_including(strategy: "desktop")).to_return(body: lighthouse)
    stub_request(:post, CRUX).with(body: hash_including("formFactor" => "DESKTOP")).to_return(status: 404, body: '{"error":{"status":"NOT_FOUND"}}')
    Rake::Task.define_task(:environment) unless Rake::Task.task_defined?(:environment)
    out, = capture_io { Rake::Task["crawlscope:pagespeed"].invoke(URL, "desktop") }
    page = JSON.parse(out).fetch("pages").first

    assert_equal "unavailable", page["coverage"]
    assert_empty page["field"]
    assert_empty page["errors"]
  end

  def test_partial_coverage_preserves_available_measurements
    stub_request(:get, PSI).with(query: hash_including(url: URL)).to_return(body: lighthouse)
    stub_request(:post, CRUX).to_return(body: record(lcp: 4000, inp: 200))
    report = Crawlscope::PageSpeed.new.call(urls: [URL])

    assert report.ok?
    assert_equal "partial", report.pages.first[:coverage]
    assert_equal "good", report.pages.first.dig(:field, "interaction_to_next_paint", :rating)
    refute report.pages.first[:field].key?("cumulative_layout_shift")
  end

  def test_failed_requests_preserve_other_sources_and_later_pages_without_leaking_errors
    stub_request(:get, PSI).with(query: hash_including(strategy: "mobile")).to_return(status: 429, body: "test-key").then.to_timeout
    stub_request(:post, CRUX).to_return(body: record(cls: "0.1")).then.to_return(body: "test-key")
    report = Crawlscope::PageSpeed.new.call(urls: [URL, "https://example.com/"])

    refute report.ok?
    assert_equal({lighthouse: "http_429"}, report.pages.first[:errors])
    assert_equal 0.1, report.pages.first.dig(:field, "cumulative_layout_shift", :p75)
    assert_equal({lighthouse: "transport_error", crux: "invalid_response"}, report.pages.last[:errors])
    refute_includes report.inspect, "test-key"
  end

  def test_other_urls_and_origin_data_cannot_supply_scores
    stub_request(:get, PSI).with(query: hash_including(url: URL)).to_return(body: lighthouse.sub("/pricing", "/login"))
    stub_request(:post, CRUX).to_return(body: record(inp: 120).sub('"url"', '"origin"'))
    report = Crawlscope::PageSpeed.new.call(urls: URL)

    refute report.ok?
    assert_nil report.pages.first[:lab_score]
    assert_empty report.pages.first[:field]
    assert_equal "error", report.pages.first[:coverage]
  end

  def test_redirects_and_invalid_percentiles_are_failures
    stub_request(:get, PSI).with(query: hash_including(url: URL)).to_return(status: 302, headers: {"Location" => "https://example.net/"})
    stub_request(:post, CRUX).to_return(body: record(lcp: "unknown"))
    report = Crawlscope::PageSpeed.new.call(urls: [URL])

    refute report.ok?
    assert_equal({lighthouse: "http_302", crux: "invalid_percentile"}, report.pages.first[:errors])
    assert_not_requested :get, "https://example.net/"
  end

  def test_rejects_invalid_targets_before_any_requests
    audit = Crawlscope::PageSpeed.new
    [[], [URL, "file:///tmp/a"], ["https://user:test-key@example.com/"], ["#{URL}?code=test-key"], ["#{URL}#secret"]].each do |urls|
      error = assert_raises(Crawlscope::ConfigurationError) { audit.call(urls: urls) }
      refute_includes error.message, "test-key"
    end
    assert_raises(Crawlscope::ConfigurationError) { audit.call(base_url: "http://localhost:3000") }
    assert_raises(Crawlscope::ConfigurationError) { Crawlscope::PageSpeed.new(strategy: "tablet") }
  end

  def test_keyless_cli_reads_a_same_origin_index_and_caps_the_sample
    ENV.delete("CRAWLSCOPE_GOOGLE_API_KEY")
    root = "https://example.com/sitemap.xml"
    child = "https://example.com/pages.xml"
    stub_request(:get, root).to_return(body: sitemap("sitemapindex", [child, child, "https://other.example/map.xml"]))
    request = stub_request(:get, child).to_return(body: sitemap("urlset", [URL, URL, "https://example.com/z", "https://other.example/page", "#{URL}?token=private"]))
    lab = stub_request(:get, PSI).with(query: hash_including(url: URL)) { |r| !r.headers.key?("X-Goog-Api-Key") }.to_return(body: lighthouse)
    out = StringIO.new
    status = Crawlscope::Cli.start(["pagespeed", "--sitemap", root, "--max-pages", "1"], out: out)

    assert_equal 0, status
    report = JSON.parse(out.string)
    assert_equal 2, report["eligible"]
    assert_equal 1, report.dig("exclusions", "sitemap:excluded_child")
    assert_equal 1, report.dig("exclusions", "sitemap:outside_origin")
    assert_equal 1, report.dig("exclusions", "sitemap:query")
    assert_equal [URL], report.fetch("pages").map { |page| page["url"] }
    assert_equal "disabled", report.dig("pages", 0, "coverage")
    assert_requested request, times: 1
    assert_requested lab, times: 1
    assert_not_requested :post, CRUX
    refute_includes out.string, "private"
  end

  def test_local_index_uses_the_configured_origin_and_keeps_available_pages_on_child_failure
    Dir.mktmpdir do |dir|
      root = File.join(dir, "index.xml")
      File.write(root, sitemap("sitemapindex", ["https://example.com/pages.xml", "missing.xml"]))
      File.write(File.join(dir, "pages.xml"), sitemap("urlset", [URL]))
      File.write(File.join(dir, "missing.xml"), "<error/>")
      config = Crawlscope::Configuration.new
      config.base_url = -> { "https://example.com" }
      config.sitemap_path = -> { root }
      config.google_api_key = -> { "configured" }
      stub_request(:get, PSI).with(query: hash_including(url: URL), headers: {"X-Goog-Api-Key" => "configured"}).to_return(body: lighthouse)
      stub_request(:post, CRUX).with(headers: {"X-Goog-Api-Key" => "configured"}).to_return(body: record(lcp: 2400))

      report = Crawlscope::PageSpeed.new(configuration: config).call
      assert_equal [URL], report.pages.map { |page| page[:url] }
      assert_equal 1, report.exclusions["sitemap:unavailable_child"]
      refute report.ok?
    end
  end

  def test_configured_site_defaults_to_its_own_sitemap_without_forwarding_credentials
    config = Crawlscope::Configuration.new
    config.base_url = "https://example.com"
    config.profile_token = "do-not-forward"
    stub_request(:get, "https://example.com/sitemap.xml").with { |r| !r.headers.key?("X-Goog-Api-Key") && !r.headers.key?("X-Profile-Token") }
      .to_return(body: sitemap("urlset", [URL]))
    stub_request(:get, PSI).with(query: hash_including(url: URL)).to_return(body: lighthouse)
    stub_request(:post, CRUX).to_return(body: record(lcp: 2000))
    out = StringIO.new
    assert_equal 0, Crawlscope::Cli.start(["pagespeed"], configuration: config, out: out)
    assert_equal URL, JSON.parse(out.string).dig("pages", 0, "url")
  end

  def test_default_sample_spreads_five_requests_across_the_sorted_inventory
    urls = (0..9).map { |i| "https://example.com/#{i}" }
    stub_request(:get, "https://example.com/sitemap.xml").to_return(body: sitemap("urlset", urls.reverse))
    lab = stub_request(:get, PSI).with(query: hash_including(strategy: "mobile")).to_return(status: 429)

    report = Crawlscope::PageSpeed.new(api_key: nil).call(base_url: "https://example.com")
    assert_equal 10, report.eligible
    assert_equal urls.values_at(0, 2, 4, 6, 8), report.pages.map { |page| page[:url] }
    assert_requested lab, times: 5
  end

  def test_invalid_sitemap_options_fail_before_google_requests
    audit = Crawlscope::PageSpeed.new
    assert_raises(Crawlscope::ConfigurationError) { audit.call(urls: [URL], sitemap_path: "other.xml") }
    assert_raises(Crawlscope::ConfigurationError) { audit.call(base_url: URL, max_pages: 0) }
    assert_raises(Crawlscope::ConfigurationError) { audit.call(base_url: URL, sitemap_path: "https://other.example/sitemap.xml") }
  end

  private

  def sitemap(root, urls)
    tag = (root == "urlset") ? "url" : "sitemap"
    items = urls.map { |url| "<#{tag}><loc>#{url}</loc></#{tag}>" }.join
    %(<#{root} xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">#{items}</#{root}>)
  end

  def lighthouse
    JSON.generate(lighthouseResult: {finalUrl: URL, categories: {performance: {score: 0.96}}})
  end

  def record(lcp: nil, inp: nil, cls: nil)
    values = {largest_contentful_paint: lcp, interaction_to_next_paint: inp, cumulative_layout_shift: cls}
    metrics = values.compact.transform_values { |value| {percentiles: {p75: value}} }
    JSON.generate(record: {key: {url: URL, formFactor: "PHONE"}, metrics: metrics})
  end
end
