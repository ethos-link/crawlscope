# frozen_string_literal: true

module Crawlscope
  module LinkMap
    class Manifest
      attr_reader :pages, :edges

      def initialize(manifest, scope:)
        @scope = scope
        input = object(manifest)
        @pages = object(input.fetch("pages", {})).to_h do |url, metadata|
          data = object(metadata)
          [scoped(url), {priority: data["priority"] == true, page_type: label(data["page_type"]), cluster: label(data["cluster"])}]
        end
        records = input.fetch("edges", [])
        raise ConfigurationError, "Link map manifest edges must be an array" unless records.is_a?(Array)

        @edges = records.map do |record|
          edge = object(record)
          type = label(edge["type"])
          reason = clean(edge["reason"])
          raise ConfigurationError, "Manifest edges require a type and reason" if type.nil? || reason.nil?

          position = edge["position"]
          if position && !%w[main nav footer sidebar unknown].include?(position)
            raise ConfigurationError, "Invalid manifest edge position"
          end

          exception = clean(edge["approved_exception"])
          if edge.key?("approved_exception") && exception.nil?
            raise ConfigurationError, "Approved exceptions require a reason"
          end

          {
            source_url: scoped(edge["source"]), target_url: scoped(edge["target"]),
            type: type, reason: reason, position: position, approved_exception: exception
          }
        end.uniq.sort_by { |edge| edge.values.map(&:to_s) }
      end

      private

      def scoped(url)
        @scope.resolve(url).first || raise(ConfigurationError, "Manifest URL is outside link map scope")
      end

      def object(value)
        raise ConfigurationError, "Link map manifest requires JSON objects" unless value.is_a?(Hash)

        value.transform_keys(&:to_s)
      end

      def label(value)
        return if value.nil?
        return value if value.is_a?(String) && value.match?(/\A[a-z0-9][a-z0-9 _-]{0,79}\z/i)

        raise ConfigurationError, "Manifest labels must be short names"
      end

      def clean(value)
        return unless value.is_a?(String)

        value = value.gsub(/[^\s]*[?#][^\s]+/) { |word| word.split(/[?#]/, 2).first }.strip[0, 300]
        value unless value.empty?
      end
    end
  end
end
