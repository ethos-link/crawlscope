# frozen_string_literal: true

module Crawlscope
  class Crawl
    def initialize(base_url:, sitemap_path:, rules:, schema_registry:, browser_factory: nil, concurrency: Configuration::DEFAULT_CONCURRENCY, fetch_executor: nil, network_idle_timeout_seconds: Configuration::DEFAULT_BROWSER_NETWORK_IDLE_TIMEOUT_SECONDS, pagination_parameters: [], profile_token: nil, renderer: :http, scroll_page: Configuration::DEFAULT_BROWSER_SCROLL_PAGE, timeout_seconds: Configuration::DEFAULT_TIMEOUT_SECONDS, allowed_statuses: Configuration::DEFAULT_ALLOWED_STATUSES)
      @base_url = base_url
      @sitemap_path = sitemap_path
      @rules = Array(rules)
      @schema_registry = schema_registry
      @browser_factory = browser_factory
      @concurrency = concurrency
      @network_idle_timeout_seconds = network_idle_timeout_seconds
      @pagination_parameters = pagination_parameters
      @profile_token = profile_token
      @renderer = renderer.to_sym
      @fetch_executor = fetch_executor || default_fetch_executor
      @scroll_page = scroll_page
      @timeout_seconds = timeout_seconds
      @allowed_statuses = allowed_statuses
    end

    def call
      validate_fetch_executor!

      urls = sitemap_urls

      @page_fetcher = page
      crawler = Crawler.new(page_fetcher: @page_fetcher, concurrency: @concurrency, fetch_executor: @fetch_executor)
      pages = crawler.call(urls)
      issues = IssueCollection.new

      pagination = pagination_pages(crawler, pages, issues)
      @target_resolver = Crawling::TargetResolver.new(
        base_url: @base_url, pages: pages + pagination, crawler: crawler
      )
      pagination_sources = pagination.select { |page| page.status == 200 && !redirected?(page) }
      scan(urls, pages, pagination_sources, issues)
      issues = collect(pages, issues)

      Result.new(
        base_url: @base_url,
        sitemap_path: @sitemap_path,
        urls: urls,
        pages: pages + pagination,
        issues: issues
      )
    ensure
      @page_fetcher&.close
    end

    private

    def sitemap_urls
      urls = Sitemap.new(
        path: @sitemap_path,
        adapter: http_adapter,
        concurrency: @concurrency,
        fetch_executor: @fetch_executor,
        profile_token: @profile_token,
        timeout_seconds: @timeout_seconds
      ).urls(base_url: @base_url)
      raise ValidationError, "No URLs found in sitemap: #{@sitemap_path}" if urls.empty?

      urls
    end

    def page
      Crawling::FetcherFactory.new(
        base_url: @base_url, renderer: @renderer, timeout_seconds: @timeout_seconds,
        browser_factory: @browser_factory, profile_token: @profile_token,
        network_idle_timeout_seconds: @network_idle_timeout_seconds,
        scroll_page: @scroll_page, adapter: http_adapter
      ).call
    end

    def http_adapter
      return unless FetchExecutor.normalize(@fetch_executor) == :async

      require "async/http/faraday"
      :async_http
    end

    def validate_fetch_executor!
      return unless @renderer == :browser && FetchExecutor.normalize(@fetch_executor) == :async

      raise ConfigurationError, "Async fetch execution is only supported with http rendering"
    end

    def default_fetch_executor
      (@renderer == :browser) ? :threaded : Configuration::DEFAULT_FETCH_EXECUTOR
    end

    def context
      Context.new(
        allowed_statuses: @allowed_statuses,
        base_url: @base_url,
        concurrency: @concurrency,
        fetch_executor: @fetch_executor,
        resolve_target: method(:resolve),
        resolve_targets: method(:resolve_all),
        schema_registry: @schema_registry
      )
    end

    def collect(pages, issues)
      reported = issues.filter_map do |issue|
        [issue.url, issue] if issue.code == :broken_internal_link
      end.to_h
      combined = Set.new
      result = IssueCollection.new
      pages.each do |page|
        if page.error
          result.add(code: :fetch_failed, severity: :error, category: :crawl, url: page.url, message: page.error, details: {})
        elsif !@allowed_statuses.include?(page.status)
          link = reported[page.normalized_url]
          details = {status: page.status}
          if link && link.details[:status] == page.status
            details.merge!(link.details)
            combined.add(link)
          end
          result.add(code: :unexpected_status, severity: :error, category: :crawl, url: page.url, message: "HTTP #{page.status}", details: details)
        elsif redirected?(page)
          result.add(code: :sitemap_redirect_url, severity: :warning, category: :sitemaps, url: page.url, message: "sitemap URL redirects to #{page.final_url}", details: {final_url: page.final_url, status: page.status})
        end
      end
      issues.each { |issue| result.add(issue) unless combined.include?(issue) }
      result
    end

    def pagination_pages(crawler, pages, issues)
      return [] if @pagination_parameters.empty? || !@rules.any?(Rules::Links)

      pagination = Crawling::Pagination.new(crawler: crawler, parameters: @pagination_parameters)
      additional = pagination.call(pages)
      if pagination.limited
        issues.add(code: :pagination_limit, severity: :notice, category: :links, url: @base_url,
          message: "Link coverage is partial: pagination exceeded #{Crawling::Pagination::MAX_PAGES} pages", details: {})
      end
      additional
    end

    def scan(urls, pages, pagination, issues)
      @rules.each do |rule|
        sources = rule.is_a?(Rules::Links) ? pages + pagination : pages
        rule.call(urls: urls, pages: sources, issues: issues, context: context)
      end
    end

    def resolve(target_url)
      resolve_all([target_url]).fetch(target_url)
    end

    def resolve_all(target_urls)
      @target_resolver.call(target_urls)
    end

    def redirected?(page)
      page.normalized_url.to_s != page.normalized_final_url.to_s
    end
  end
end
