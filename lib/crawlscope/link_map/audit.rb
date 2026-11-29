# frozen_string_literal: true

module Crawlscope
  module LinkMap
    class Audit
      REDIRECT_STATUSES = [301, 302, 303, 307, 308].freeze
      BATCH_SIZE = 32
      MAX_PAGE_BYTES = 5 * 1024 * 1024

      def initialize(base_url:, sitemap_path: nil, roots: nil, inventory: [], manifest: {}, paths: ["/"], exclude_paths: [],
        max_pages: 10_000, max_edges: 100_000, follow_limit: 0, follow_depth: 3,
        concurrency: Configuration::DEFAULT_CONCURRENCY, fetch_executor: Configuration::DEFAULT_FETCH_EXECUTOR,
        timeout_seconds: Configuration::DEFAULT_TIMEOUT_SECONDS, pagination_parameters: [])
        @scope = Scope.new(base_url, paths: paths, exclude_paths: exclude_paths, pagination_parameters: pagination_parameters)
        @sitemap_path = sitemap_path
        @roots = roots.nil? ? ["#{@scope.origin}/"] : Array(roots)
        @inventory = inventory
        @manifest = manifest
        @max_pages = limit(max_pages, "max_pages", 1)
        @max_edges = limit(max_edges, "max_edges", 1)
        @follow_limit = limit(follow_limit, "follow_limit", 0)
        @follow_depth = limit(follow_depth, "follow_depth", 1)
        @fetch_executor = fetch_executor
        @concurrency = concurrency
        @timeout_seconds = timeout_seconds
      end

      def call
        roots = prepare_graph
        manifest = Manifest.new(@manifest, scope: @scope)
        inventory = scoped_urls(@inventory, "inventory")
        @executor = FetchExecutor.build(name: @fetch_executor, concurrency: @concurrency)
        @http = Http.new(base_url: @scope.origin, timeout_seconds: @timeout_seconds, adapter: http_adapter, follow_redirects: false)
        sitemap = SitemapUrls.new(source: @sitemap_path, http: @http, scope: @scope, exclusions: @exclusions).call
        @robots = RobotsPolicy.new(@http.fetch("#{@scope.origin}/robots.txt", max_body_bytes: RobotsPolicy::MAX_BYTES, parse_html: false))
        fetch(roots | sitemap)
        remaining = @follow_limit
        depths = reachability(roots) do |frontier, depth|
          if @follow_limit.positive? && depth <= @follow_depth
            remaining -= fetch(frontier, limit: remaining)
          end
        end
        assign_exclusions(@edges.filter_map { |edge| edge[:target_url] }.uniq | inventory | manifest.pages.keys |
          manifest.edges.flat_map { |edge| edge.values_at(:source_url, :target_url) })

        graph(sitemap: sitemap, roots: roots, depths: depths, robots: @robots.state, manifest: manifest, inventory: inventory)
      ensure
        @http&.close
      end

      def from_pages(urls:, pages:)
        roots = prepare_graph
        sitemap = scoped_urls(urls, "sitemap")
        pages.each do |page|
          url, reason = @scope.resolve(page.url, pagination: true)
          if reason
            @exclusions["page:#{reason}"] += 1
            next
          end

          final, reason = @scope.resolve(page.final_url || page.url, pagination: true)
          if reason
            @responses[url] = {coverage: reason}
            next
          end

          # Validation exposes the final response after redirects.
          status = (page.status if url == final)
          record(url, status, page, final, nil)
        end
        graph(sitemap: sitemap, roots: roots, depths: reachability(roots), robots: nil)
      end

      private

      def prepare_graph
        @exclusions = Hash.new(0)
        @responses = {}
        @edges = []
        @outgoing = Hash.new { |hash, url| hash[url] = [] }
        @extracted = Set.new
        @truncated = Set.new
        @attempted = 0
        @extractor = Extractor.new(scope: @scope, exclusions: @exclusions)
        roots = scoped_urls(@roots, "root")
        raise ConfigurationError, "Link map requires at least one entry root in scope" if roots.empty?

        roots
      end

      def http_adapter
        return unless FetchExecutor.normalize(@fetch_executor) == :async

        require "async/http/faraday"
        :async_http
      end

      def graph(sitemap:, roots:, depths:, robots:, manifest: Manifest.new({}, scope: @scope), inventory: [])
        Graph.new(
          responses: @responses, occurrences: @edges, depths: depths, sitemap: sitemap, inventory: inventory,
          manifest: manifest, roots: roots, exclusions: @exclusions, robots: robots, truncated: @truncated
        ).report
      end

      def limit(value, name, minimum)
        limit = value.is_a?(Integer) ? value : Integer(value, 10)
        return limit if limit >= minimum

        raise ArgumentError
      rescue ArgumentError, TypeError
        raise ConfigurationError, "Link map #{name} must be an integer >= #{minimum}"
      end

      def scoped_urls(values, origin)
        Array(values).filter_map do |value|
          url, reason = @scope.resolve(value)
          @exclusions["#{origin}:#{reason}"] += 1 if reason
          url
        end.uniq.sort
      end

      def fetch(urls, limit: @max_pages)
        allowed = assign_exclusions(urls)
        count = [@max_pages - @attempted, limit].min
        selected = allowed.take(count)
        allowed.drop(count).each { |url| @responses[url] = {coverage: "page_limit"} }
        @attempted += selected.size
        selected.each_slice(BATCH_SIZE) do |batch|
          @executor.call(batch) { |url| [url, visit(url)] }.each do |url, (status, last, final_url, redirect_exclusion)|
            record(url, status, last, final_url, redirect_exclusion)
          end
        end
        selected.size
      end

      def assign_exclusions(urls)
        urls.reject { |url| @responses.key?(url) }.filter_map do |url|
          reason = @robots.exclusion(url)
          next url unless reason

          @responses[url] = {coverage: reason}
          nil
        end
      end

      def visit(url)
        last = @http.fetch(url, max_body_bytes: MAX_PAGE_BYTES)
        status = last.status
        final = url
        visited = Set.new([url])
        while REDIRECT_STATUSES.include?(last.status)
          target, reason = @scope.resolve(last.header("location"), base: final)
          reason ||= @robots.exclusion(target)
          return [status, last, final, reason] if reason
          return [status, last, final, "redirect_limit"] if visited.size > Http::MAX_REDIRECTS || !visited.add?(target)

          final = target
          last = @http.fetch(final, max_body_bytes: MAX_PAGE_BYTES)
        end

        [status, last, final, nil]
      end

      def record(url, status, last, final, redirect_exclusion)
        observed = page_record(last, final)
        redirect = final != url || REDIRECT_STATUSES.include?(status)
        if final != url
          @responses[final] = observed unless @responses[final]&.key?(:status)
        end
        @responses[url] = observed.merge(
          status: status, resolved_url: final, redirect: redirect,
          redirect_exclusion: redirect_exclusion,
          indexable: redirect ? false : observed[:indexable]
        )
        return unless observed[:html] && @extracted.add?(final)

        @extractor.each(last, final) do |edge|
          if @edges.size == @max_edges
            @exclusions["link:edge_limit"] += 1
            @truncated << final
            break
          end

          @edges << edge
          @outgoing[final] << edge
        end
      end

      def page_record(page, url)
        type = page.header("content-type").to_s.downcase
        html = !page.error && page.status == 200 && page.html? && (type.empty? || type.include?("text/html"))
        doc = (page.doc if html)
        base = @scope.document_base(doc, url)
        canonical = Documents::Canonical.new(doc: doc, base_url: base)
        canonical_url, canonical_exclusion = @scope.resolve(canonical.href, base: base) if canonical.present?
        noindex = Documents::Robots.noindex_header?(page.headers) || Documents::Robots.noindex_meta?(doc)
        noncanonical = canonical.present? && canonical_url != url

        {
          status: page.status, resolved_status: page.status, resolved_url: url, html: html,
          coverage: page.error ? "fetch_failed" : "fetched",
          canonical_url: canonical_url, canonical_exclusion: canonical_exclusion,
          noncanonical: noncanonical, indexable: page.status.nil? ? nil : html && !noindex && !noncanonical,
          redirect: REDIRECT_STATUSES.include?(page.status)
        }
      end

      def reachability(roots)
        frontier = roots
        seen = Set.new
        expanded = Set.new
        depths = {}
        depth = 0
        until frontier.empty?
          seen.merge(frontier)
          yield(frontier, depth) if block_given?

          next_frontier = []
          frontier.each do |url|
            response = @responses[url]
            next unless response && response[:html]

            final = response.fetch(:resolved_url)
            depths[url] ||= depth
            depths[final] ||= depth
            next unless expanded.add?(final)

            @outgoing.fetch(final, []).each do |edge|
              target = edge[:target_url]
              next_frontier << target if target && !edge[:nofollow] && !seen.include?(target)
            end
          end
          frontier = next_frontier.uniq.sort
          depth += 1
        end
        depths
      end
    end
  end
end
