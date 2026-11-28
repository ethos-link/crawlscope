# frozen_string_literal: true

module Crawlscope
  module LinkMap
    class SitemapUrls
      MAX_SITEMAPS = 100
      MAX_BYTES = 52_428_800
      MAX_URLS = 100_000

      def initialize(source:, http:, scope:, exclusions:)
        @source = source.to_s
        @http = http
        @scope = scope
        @exclusions = exclusions
      end

      def call
        remote = @source.match?(%r{\A[a-z][a-z0-9+.-]*://}i)
        root = remote ? remote_source(@source) : File.realpath(@source)
        raise ConfigurationError, "Link map sitemap URL must be on the configured origin" unless root

        directory = File.dirname(root)
        pending = [root]
        seen = Set.new(pending)
        urls = Set.new
        pending.each do |source|
          name, locations = Sitemap.locations(read(source, remote: remote))
          raise ValidationError, "Unexpected link map sitemap root" unless locations

          if name == "urlset"
            locations.each do |location|
              url, reason = @scope.resolve(location.text.strip)
              if reason
                @exclusions["sitemap:#{reason}"] += 1
              elsif urls.size < MAX_URLS || urls.include?(url)
                urls.add(url)
              else
                @exclusions["sitemap:url_limit"] += 1
              end
            end
          else
            locations.each do |location|
              child = remote ? remote_source(location.text.strip, base: source) : local_source(location.text.strip, source, directory)
              if child && seen.include?(child)
                next
              elsif !child
                @exclusions["sitemap:excluded_child"] += 1
              elsif seen.size >= MAX_SITEMAPS
                @exclusions["sitemap:limit"] += 1
              else
                seen.add(child)
                pending << child
              end
            end
          end
        rescue ValidationError, SystemCallError
          raise ValidationError, "Unable to read the link map sitemap" if source == root

          @exclusions["sitemap:unavailable_child"] += 1
        end
        urls.to_a.sort
      rescue SystemCallError
        raise ValidationError, "Unable to read the link map sitemap"
      end

      private

      def read(source, remote:)
        if remote
          response = @http.fetch(source, max_body_bytes: MAX_BYTES, parse_html: false)
          raise ValidationError, "Sitemap fetch failed" unless response.status == 200

          body = response.body
        else
          raise ValidationError, "Sitemap is not a regular file" unless File.file?(source)

          body = File.binread(source, MAX_BYTES + 1)
        end
        raise ValidationError, "Sitemap exceeded its byte limit" if body.bytesize > MAX_BYTES

        body
      end

      def remote_source(value, base: "#{@scope.origin}/")
        @scope.resolve(value, base: base, control: true).first
      end

      def local_source(value, source, directory)
        uri = URI.parse(value)
        return if uri.query || uri.fragment || uri.userinfo || uri.path.to_s.empty?
        return if uri.host && !remote_source(value)

        path = uri.host ? File.basename(uri.path) : uri.path
        return if Pathname.new(path).absolute?

        candidate = File.realpath(path, File.dirname(source))
        candidate if candidate.start_with?("#{directory.chomp("/")}/")
      rescue URI::Error, SystemCallError
        nil
      end
    end
  end
end
