# frozen_string_literal: true

require "faraday"
require "json"

module Crawlscope
  class PageSpeed
    DEFAULT_MAX_PAGES = 5
    LIGHTHOUSE = "https://www.googleapis.com/pagespeedonline/v5/runPagespeed"
    CRUX = "https://chromeuxreport.googleapis.com/v1/records:queryRecord"
    DEVICES = {"mobile" => "PHONE", "desktop" => "DESKTOP"}.freeze
    THRESHOLDS = {
      "largest_contentful_paint" => [2500, 4000],
      "interaction_to_next_paint" => [200, 500],
      "cumulative_layout_shift" => [0.1, 0.25]
    }.freeze

    Report = Data.define(:strategy, :pages, :eligible, :exclusions) do
      def ok?
        return false if exclusions.fetch("sitemap:unavailable_child", 0).positive?

        pages.all? { |page| page[:errors].empty? && page[:field].values.none? { |metric| metric[:rating] == "poor" } }
      end
    end

    def initialize(strategy: "mobile", configuration: Crawlscope.configuration, api_key: configuration.google_api_key)
      raise ConfigurationError, "Choose mobile or desktop" unless DEVICES.key?(strategy)

      @strategy = strategy
      @configuration = configuration
      @keyed = !api_key.to_s.strip.empty?
      @client = Faraday.new do |connection|
        connection.options.open_timeout = 5
        connection.options.timeout = 90
        connection.headers["X-Goog-Api-Key"] = api_key if @keyed
        connection.adapter :net_http
      end
    end

    def call(urls: [], sitemap_path: nil, base_url: nil, max_pages: DEFAULT_MAX_PAGES)
      exclusions = Hash.new(0)
      targets = Array(urls).map { |url| target(url) }.uniq
      if targets.empty?
        raise ConfigurationError, "max_pages must be a positive integer" unless max_pages.is_a?(Integer) && max_pages.positive?

        inventory = sitemap_urls(sitemap_path, base_url, exclusions)
        raise ValidationError, "No eligible PageSpeed URLs in sitemap" if inventory.empty?

        eligible = inventory.size
        count = [max_pages, eligible].min
        targets = Array.new(count) { |i| inventory[i * eligible / count] }
      elsif sitemap_path || base_url
        raise ConfigurationError, "Choose explicit URLs or a sitemap"
      end

      Report.new(strategy: @strategy, pages: targets.map { |url| measure(url) },
        eligible: eligible || targets.size, exclusions: exclusions)
    end

    private

    def sitemap_urls(source, base, exclusions)
      source ||= @configuration.sitemap_path unless base
      base ||= @configuration.base_url
      base ||= source if Url.remote?(source)
      raise ConfigurationError, "Supply the public origin for the sitemap" if base.to_s.empty?

      scope = LinkMap::Scope.new(target(base), paths: ["/"], exclude_paths: [])
      source ||= "#{scope.origin}/sitemap.xml"
      http = Http.new(base_url: scope.origin, timeout_seconds: @configuration.timeout_seconds, follow_redirects: false)
      LinkMap::SitemapUrls.new(source: source, http: http, scope: scope, exclusions: exclusions).call
    ensure
      http&.close
    end

    def target(url)
      uri = URI.parse(url.to_s)
      if uri.is_a?(URI::HTTP) && uri.host && !uri.userinfo && !uri.query && !uri.fragment
        if %w[localhost 127.0.0.1 ::1].include?(uri.hostname.downcase)
          raise ConfigurationError, "PageSpeed requires a public URL"
        end
        return uri.normalize.to_s
      end
      raise ConfigurationError, "Use HTTP(S) URLs without credentials, queries or fragments"
    rescue URI::Error
      raise ConfigurationError, "Invalid PageSpeed URL"
    end

    def measure(url)
      errors = {}
      lab = fetch(:lighthouse, errors) { lab_score(url) }
      field = @keyed ? fetch(:crux, errors) { field_metrics(url) } : nil
      coverage = if !@keyed
        "disabled"
      elsif errors.key?(:crux)
        "error"
      elsif field.empty?
        "unavailable"
      elsif field.size < THRESHOLDS.size
        "partial"
      else
        "complete"
      end
      {url: url, lab_score: lab, field: field || {}, coverage: coverage, errors: errors}
    end

    def lab_score(url)
      params = {url: url, strategy: @strategy, fields: "lighthouseResult(finalUrl,categories/performance/score,runtimeError)"}
      response = @client.get(LIGHTHOUSE, params)
      result = parse(response).fetch("lighthouseResult")
      raise ValidationError, "unexpected_page" unless result.is_a?(Hash) && result["finalUrl"] == url

      score = result.dig("categories", "performance", "score")
      raise ValidationError, "invalid_lab_result" unless score.is_a?(Numeric) && score.between?(0, 1) && !result["runtimeError"]
      score
    end

    def field_metrics(url)
      device = DEVICES.fetch(@strategy)
      body = JSON.generate(url: url, formFactor: device, metrics: THRESHOLDS.keys)
      response = @client.post(CRUX, body, {"Content-Type" => "application/json"})
      if response.status == 404
        error = JSON.parse(response.body)
        return {} if error.is_a?(Hash) && error.dig("error", "status") == "NOT_FOUND"
      end

      record = parse(response).fetch("record")
      unless record.is_a?(Hash) && record.dig("key", "url") == url && record.dig("key", "formFactor") == device
        raise ValidationError, "unexpected_record"
      end

      metrics(record.fetch("metrics"))
    end

    def parse(response)
      raise ValidationError, "http_#{response.status}" unless response.success?
      data = JSON.parse(response.body)
      raise ValidationError, "invalid_response" unless data.is_a?(Hash)
      data
    end

    def fetch(source, errors)
      yield
    rescue ValidationError => error
      errors[source] = error.message
      nil
    rescue Faraday::Error
      errors[source] = "transport_error"
      nil
    rescue JSON::ParserError, KeyError, TypeError
      errors[source] = "invalid_response"
      nil
    end

    def metrics(values)
      raise ValidationError, "invalid_response" unless values.is_a?(Hash)

      values.slice(*THRESHOLDS.keys).to_h do |name, metric|
        value = Float(metric.dig("percentiles", "p75"), exception: false) if metric.is_a?(Hash)
        raise ValidationError, "invalid_percentile" unless value&.finite? && value >= 0

        good, poor = THRESHOLDS.fetch(name)
        rating = if value <= good
          "good"
        elsif value <= poor
          "needs_improvement"
        else
          "poor"
        end
        [name, {p75: value, rating: rating}]
      end
    end
  end
end
