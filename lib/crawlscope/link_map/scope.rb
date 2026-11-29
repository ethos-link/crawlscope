# frozen_string_literal: true

module Crawlscope
  module LinkMap
    class Scope
      MAX_URL_BYTES = 2_048

      attr_reader :origin

      def initialize(base_url, paths:, exclude_paths:, pagination_parameters: [])
        base = URI.parse(base_url.to_s)
        unless base.is_a?(URI::HTTP) && base.host && !base.userinfo && !base.query && !base.fragment
          raise ConfigurationError, "Link map requires a public HTTP(S) base URL without credentials, query, or fragment"
        end

        @origin = base.normalize.origin
        @link_scope = Rules::Links::Scope.new
        @paths = path_prefixes(paths)
        @exclude_paths = path_prefixes(exclude_paths)
        @pagination_parameters = pagination_parameters
      rescue URI::Error
        raise ConfigurationError, "Invalid link map base URL"
      end

      def resolve(value, base: "#{origin}/", control: false, pagination: false)
        return [nil, "invalid_url"] unless value.is_a?(String) && !value.empty? && value.bytesize <= MAX_URL_BYTES

        uri = URI.join(base, value)
        return [nil, "unsupported_scheme"] unless uri.is_a?(URI::HTTP)
        return [nil, "credentials"] if uri.userinfo
        return [nil, "outside_origin"] unless RequestHeaders.same_origin?(uri.normalize.to_s, base_url: origin)

        uri = uri.normalize
        path = self.class.normalize_path(uri.path)
        return [nil, "unsafe_path"] if path.match?(%r{(?:\A|/)\.{1,2}(?:/|\z)|//|;|%(?:[01][\da-f]|2[35f]|3[bf]|5c|7f)}i)
        return [nil, "outside_paths"] unless control || included_path?(path)
        return [nil, "query"] if uri.query && (!pagination || !pagination_target(uri.to_s, source: uri.to_s))

        uri.path = path
        uri.fragment = nil
        [uri.to_s, nil]
      rescue URI::Error, ArgumentError
        [nil, "invalid_url"]
      end

      def pagination_target(href, source:)
        Crawling::Pagination.target(href, source: source, parameters: @pagination_parameters)
      end

      def self.normalize_path(path)
        path.gsub(/%([\da-f]{2})/i) do |escape|
          byte = Regexp.last_match(1).hex.chr
          byte.match?(/[a-z0-9._~-]/i) ? byte : escape.upcase
        end
      end

      def document_base(doc, url)
        href = doc&.at_css("base[href]")&.[]("href")
        href ? URI.join(url, href.strip).to_s : url
      rescue URI::Error
        url
      end

      private

      def path_prefixes(paths)
        Array(paths).map do |path|
          unless path.is_a?(String) && path.start_with?("/") && !path.match?(%r{[%?#]|//|(?:\A|/)\.{1,2}(?:/|\z)})
            raise ConfigurationError, "Link map path prefixes must be absolute URL paths"
          end

          path.chomp("/")
        end
      end

      def included_path?(path)
        @link_scope.crawlable_source_path?(path) &&
          @paths.any? { |prefix| within?(path, prefix) } &&
          @exclude_paths.none? { |prefix| within?(path, prefix) }
      end

      def within?(path, prefix)
        path == prefix || path.start_with?("#{prefix}/")
      end
    end
  end
end
