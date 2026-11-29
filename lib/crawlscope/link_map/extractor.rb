# frozen_string_literal: true

module Crawlscope
  module LinkMap
    class Extractor
      MAX_TEXT = 300
      POSITIONS = {
        "nav" => "nav", "navigation" => "nav", "footer" => "footer",
        "contentinfo" => "footer", "aside" => "sidebar", "complementary" => "sidebar",
        "main" => "main", "article" => "main"
      }.freeze

      def initialize(scope:, exclusions:)
        @scope = scope
        @exclusions = exclusions
      end

      def each(page, source)
        base = @scope.document_base(page.doc, source)
        page_nofollow = nofollow?(Documents::Robots.header_value(page.headers, "x-robots-tag")) ||
          page.doc.css(Documents::Robots::ROBOTS_META_SELECTOR).any? { |node| nofollow?(node["content"].to_s) }

        page.doc.css(Rules::Links::LINK_SELECTORS).each do |node|
          href = node["href"].strip
          next if href.empty? || href.start_with?("#")

          rel = node["rel"].to_s.downcase.split.uniq.sort & %w[alternate author bookmark external help license next nofollow noopener noreferrer prev search sponsored tag ugc]
          continuation = @scope.pagination_target(href, source: source) if rel.include?("next")
          target, reason = @scope.resolve(continuation || href, base: base, pagination: !continuation.nil?)
          @exclusions["link:#{reason}"] += 1 if reason
          next unless target || reason == "query"

          position = position(node)
          yield({
            source_url: source, raw_href: href.split(/[?#]/, 2).first, target_url: target,
            anchor_text: text(node.text), image_alt: text(node.css("img[alt]").map { |image| image["alt"] }.join(" ")),
            rel: rel, position: position, contextual: position == "main", exclusion: reason,
            nofollow: page_nofollow || rel.include?("nofollow")
          })
        end
      end

      private

      def nofollow?(value)
        Documents::Robots.new(value).nofollow?
      end

      def position(node)
        nearest = node.ancestors.filter_map { |parent| POSITIONS[parent["role"]] || POSITIONS[parent.name] }
        nearest.find { |value| value != "main" } || nearest.first || "unknown"
      end

      def text(value)
        value.gsub(/[^\s]*[?#][^\s]+/) { |word| word.split(/[?#]/, 2).first }
          .gsub(/\s+/, " ").strip[0, MAX_TEXT]
      end
    end
  end
end
