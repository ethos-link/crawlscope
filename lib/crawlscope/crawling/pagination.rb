# frozen_string_literal: true

module Crawlscope
  module Crawling
    class Pagination
      MAX_PAGES = 2_500
      NEXT_LINKS = 'a[rel~="next"][href]:not([rel~="nofollow"])'

      attr_reader :limited

      def self.target(href, source:, parameters:)
        return if parameters.empty? || href.to_s.empty? || href.bytesize > 2_048

        target = URI.join(source, href)
        return unless target.query && !target.userinfo && RequestHeaders.same_origin?(target.to_s, base_url: source)
        return unless Url.path(target.to_s) == Url.path(source)
        keys = URI.decode_www_form(target.query).map(&:first)
        return if keys.empty? || keys.uniq.size != keys.size
        return unless keys.all? { |key| parameters.include?(key) }

        Url.normalize(target.to_s, base_url: source)
      rescue URI::Error, ArgumentError
        nil
      end

      def initialize(crawler:, parameters:)
        @crawler = crawler
        @parameters = parameters
        @limited = false
      end

      def call(pages)
        seen = pages.map(&:normalized_url).to_set
        additional = []
        frontier = pages

        loop do
          urls = frontier.flat_map { |page| next_urls(page) }.select { |url| seen.add?(url) }
          break if urls.empty?

          remaining = MAX_PAGES - additional.size
          @limited ||= urls.size > remaining
          break if remaining.zero?

          frontier = @crawler.call(urls.take(remaining))
          additional.concat(frontier)
        end

        additional
      end

      private

      def next_urls(page)
        return [] unless page.status == 200 && page.html? && page.normalized_url == page.normalized_final_url

        page.doc.css(NEXT_LINKS).filter_map do |node|
          self.class.target(node["href"], source: page.normalized_url, parameters: @parameters)
        end
      end
    end
  end
end
