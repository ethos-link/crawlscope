# frozen_string_literal: true

module Crawlscope
  module LinkMap
    class RobotsPolicy
      MAX_BYTES = 512_000

      attr_reader :state

      def initialize(response)
        body = response.body.to_s.dup.force_encoding(Encoding::UTF_8)
        @state = if response.status == 200 && body.bytesize <= MAX_BYTES && body.valid_encoding? &&
            !Documents::Robots.header_value(response.headers, "content-type").match?(/html/i)
          "loaded"
        elsif [404, 410].include?(response.status)
          "absent"
        else
          "unavailable"
        end
        @rules = (@state == "loaded") ? parse(body.delete_prefix("\uFEFF")) : []
      end

      def exclusion(url)
        return "robots_unavailable" if state == "unavailable"

        path = URI.parse(url).path
        rule = @rules.find { |pattern, _allow| pattern.match?(path) }
        "robots_disallowed" if rule && !rule.last
      rescue Regexp::TimeoutError
        "robots_unavailable"
      end

      private

      def parse(body)
        groups = []
        agents = []
        rules = []
        body.each_line do |line|
          field, value = line.split("#", 2).first.to_s.split(":", 2).map(&:strip)
          next if value.nil?

          case field.downcase
          when "user-agent"
            unless rules.empty?
              groups << [agents, rules]
              agents = []
              rules = []
            end
            agents << value.downcase
          when "allow", "disallow"
            rules << [value, field.casecmp?("allow")] unless agents.empty?
          end
        end
        groups << [agents, rules]

        matching = groups.select { |names, _| names.include?("crawlscope") }
        matching = groups.select { |names, _| names.include?("*") } if matching.empty?
        matching.flat_map(&:last).reject { |path, _| path.empty? }
          .sort_by { |path, allow| [-path.bytesize, allow ? 0 : 1] }
          .map { |path, allow| [compile(path), allow] }
      end

      def compile(path)
        path = Scope.normalize_path(URI::DEFAULT_PARSER.escape(path, /[^\x00-\x7F]/))
        anchored = path.end_with?("$")
        pattern = Regexp.escape(path.delete_suffix("$")).gsub('\\*', ".*")
        Regexp.new("\\A#{pattern}#{'\\z' if anchored}", timeout: 0.05)
      end
    end
  end
end
