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

  def test_requires_explicit_targets_and_key_before_any_requests
    audit = Crawlscope::PageSpeed.new
    [[], [URL, "file:///tmp/a"], ["https://user:test-key@example.com/"], ["#{URL}?code=test-key"], ["#{URL}#secret"]].each do |urls|
      error = assert_raises(Crawlscope::ConfigurationError) { audit.call(urls: urls) }
      refute_includes error.message, "test-key"
    end
    assert_raises(Crawlscope::ConfigurationError) { Crawlscope::PageSpeed.new(api_key: "") }
    assert_raises(Crawlscope::ConfigurationError) { Crawlscope::PageSpeed.new(strategy: "tablet") }
  end

  private

  def lighthouse
    JSON.generate(lighthouseResult: {finalUrl: URL, categories: {performance: {score: 0.96}}})
  end

  def record(lcp: nil, inp: nil, cls: nil)
    values = {largest_contentful_paint: lcp, interaction_to_next_paint: inp, cumulative_layout_shift: cls}
    metrics = values.compact.transform_values { |value| {percentiles: {p75: value}} }
    JSON.generate(record: {key: {url: URL, formFactor: "PHONE"}, metrics: metrics})
  end
end
